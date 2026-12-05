# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class ArticlesController < ApplicationController
  include WebOnlyFormats
  include RateLimiting
  # show는 respond_to로 `.md`(text/markdown) 표현을 정식 제공한다.
  # JSON 분기는 없으므로 그쪽은 respond_to가 알아서 406으로 끊는다.
  skip_before_action :ensure_web_format, only: %i[show]

  skip_before_action :authenticate_user!, only: %i[ index show ]

  before_action :set_article, only: %i[ show ]
  # 기사 등록은 요약·임베딩 LLM 비용이 든다. 상수는 RateLimiting에 두고 API 컨트롤러와 공유한다.
  GLOBAL_CREATE_LIMIT = RateLimiting::ARTICLE_CREATE_GLOBAL_LIMIT
  rate_limit to: RateLimiting::ARTICLE_CREATE_USER_LIMIT, within: 1.hour, by: :rate_limit_key, with: :render_rate_limit_error, unless: :rate_limit_exempt?, only: :create
  rate_limit to: GLOBAL_CREATE_LIMIT, within: 1.hour, by: -> { "all" }, with: :render_rate_limit_error, unless: :rate_limit_exempt?, name: "global", only: :create

  include Pagy::Method

  # GET /articles
  def index
    cacheable_page!

    search = normalized_search_term
    source = search.present? && params[:source] == "google" ? :google : :ruby_news
    if source == :google
      render Views::Articles::Index.new(search:, source:)
      return
    end

    # `:offset`은 Pagy의 기본값이지만 명시한다: relation 인자가 타입 붙으면
    # bare `pagy(relation)` 호출을 Sorbet이 거부한다(gem RBI 인자 순서 결함).
    # 람다로 감싼 건 `:offset`을 끼워 넣기 위해서다.
    search_result = Articles::Search.index_html(search:, pagy: ->(relation) { pagy(:offset, relation) })
    render Views::Articles::Index.new(
      pagy: search_result.pagy,
      articles: search_result.articles,
      sidebar_tags: sidebar_tags,
      recent_blog_posts: Post.recent_published_blogs,
      search: search,
      source: source,
      liked_article_ids: liked_article_ids(search_result.articles),
      boosted_article_ids: boosted_article_ids(search_result.articles),
      suggestions: search_result.suggestions
    )
  end

  # HTML 상세는 SPA 셸이 그린다. 여기서는 .md(text/markdown) 표현만 제공하고,
  # 확장자 .html 등으로 들어온 HTML 요청은 SPA 상세 경로로 보낸다.
  def show
    respond_to do |format|
      format.html { redirect_to article_path(@article), status: :moved_permanently }
      format.md { render markdown: @article }
    end
  end

  # GET /articles/new
  def new
    @article = Article.new(user: current_user)
    render Views::Articles::New.new(article: @article)
  end

  # POST /articles
  def create
    url = @submitted_url = article_params[:url]&.strip
    @article = Article.new(url:, origin_url: url, user: User.first_bot)

    case Articles::Submission.save_submitted(@article, user_id: current_user.id)
    when :created
      current_user.like!(@article)
      ArticleJob.perform_later(@article.id)
      redirect_to article_path(@article), notice: t("articles.create.success")
    when :duplicate
      respond_with_existing_article
    when :discarded
      # 폐기된 행은 보존하되 폼은 새 URL을 POST로 등록할 수 있는 새 객체를 사용한다.
      @article = Article.new(url: @submitted_url)
      @article.errors.add(:base, :discarded_url)
      render_new_article
    when :invalid
      # 폼에 없는 origin_url의 검증 항목명을 노출하지 않는다.
      if @article.errors.of_kind?(:origin_url, :taken)
        @article.errors.delete(:origin_url, :taken)
        @article.errors.add(:base, :partial_duplicate)
      end
      render_new_article
    else
      raise "Unexpected article submission result"
    end
  end

  private
    # Use callbacks to share common setup or constraints between actions.
    def set_article
      id = params[:id]
      return head :bad_request if id.blank?

      @article = Article.kept.friendly.find(id)
    end

    # Only allow a list of trusted parameters through.
    def article_params
      params.require(:article).permit(:url)
    rescue ActionController::ParameterMissing
      # Return empty parameters if article params are missing
      ActionController::Parameters.new({}).permit!
    end

    # 겹친 기사가 살아 있으면 그 기사로 보낸다. 삭제된 기사면 404로 보내지 않고 재등록을
    # 막는 이유를 알리고, 찾지 못하면(slug 충돌 재발 등) 다시 시도를 안내한다.
    def respond_with_existing_article
      existing = Articles::Submission.existing_for(@article)
      if existing&.kept?
        redirect_to article_path(existing), notice: t("articles.create.already_exists")
        return
      end

      # 중복 판정의 URL 오류만 안내 문구로 치환하고 다른 검증 오류는 보존한다.
      @article.errors.delete(:url, :taken)
      @article.errors.delete(:origin_url, :taken)
      @article.errors.add(:base, existing ? :discarded_url : :submit_conflict)
      render_new_article
    end

    def render_new_article
      @article.url = @submitted_url
      render Views::Articles::New.new(article: @article), status: :unprocessable_entity
    end

    def liked_article_ids(articles)
      Like.liked_ids_for(
        liker: current_user,
        likeable_type: "Article",
        likeable_ids: articles.map(&:id)
      )
    end

    def boosted_article_ids(articles)
      Boost.boosted_ids_for(
        booster: current_user,
        boostable_type: "Article",
        boostable_ids: articles.map(&:id)
      )
    end

    def sidebar_tags
      @sidebar_tags ||= Tag.for_sidebar
    end

    def normalized_search_term
      Articles::SearchTerm.normalize(params[:search])
    end
end
