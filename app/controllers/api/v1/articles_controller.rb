# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class Api::V1::ArticlesController < Api::V1::BaseController
  include Pagy::Method
  include RateLimiting

  skip_before_action :authenticate_user!, only: %i[index search others tag show similar markdown comments]
  # 기사 등록은 요약·임베딩 LLM 비용이 든다. 회원별 한도에 더해, 계정을 여러 개 만들어
  # 우회해도 시간당 비용이 묶이도록 전체 상한을 둔다. 한도 값은 RateLimiting 상수다.
  # scope "articles"는 지운 HTML 등록과 카운터를 공유하던 값이다. 바꾸면 진행 중인 카운터가 초기화된다.
  rate_limit to: RateLimiting::ARTICLE_CREATE_USER_LIMIT, within: 1.hour, scope: "articles", by: :rate_limit_key, with: :render_create_rate_limited, unless: :rate_limit_exempt?, only: :create
  rate_limit to: RateLimiting::ARTICLE_CREATE_GLOBAL_LIMIT, within: 1.hour, scope: "articles", by: -> { "all" }, with: :render_create_rate_limited, unless: :rate_limit_exempt?, name: "global", only: :create

  def index
    scope = Articles::Query.index_json
    @pagy, @articles = pagy(:keyset, scope)
    render json: serialize_collection(@articles, @pagy, scope)
  end

  # 후보와 순서는 SPA 검색 셸의 ItemList(SpaMeta)와 같은 Articles::Search.index_html을 쓴다(관련도 순, 페이지 번호).
  # Pagy는 범위 밖 page에 빈 결과를 준다(raise_range_error 기본값 꺼짐).
  def search
    term = Articles::SearchTerm.normalize(params[:q])
    raise ActionController::ParameterMissing, :q if term.nil?

    result = Articles::Search.index_html(search: term, pagy: ->(relation) { pagy(:offset, relation) })
    articles = result.articles
    render json: {
      articles: ArticleSerializer.new(articles, params: {
        liked_ids: liked_article_ids(articles),
        boosted_ids: boosted_article_ids(articles)
      }).serializable_hash,
      count: result.pagy.count,
      page: result.pagy.page,
      pages: result.pagy.pages,
      suggestions: result.suggestions
    }
  end

  def others
    scope = Articles::Query.others
    @pagy, @articles = pagy(:keyset, scope)
    render json: serialize_collection(@articles, @pagy, scope)
  end

  def tag
    scope = Articles::Query.tagged(params[:keyword].to_s)
    @pagy, @articles = pagy(:keyset, scope)
    render json: serialize_collection(@articles, @pagy, scope)
  end

  def show
    article = Article.kept.friendly.find(params[:id])
    render json: {
      article: ArticleDetailSerializer.new(article, params: {
        liked_ids: liked_article_ids([ article ]),
        boosted_ids: boosted_article_ids([ article ])
      }).serializable_hash
    }
  end

  def similar
    article = Article.kept.friendly.find(params[:id])
    articles = Articles::Similar.for(article).to_a
    render json: {
      articles: ArticleSerializer.new(articles, params: {
        liked_ids: liked_article_ids(articles),
        boosted_ids: boosted_article_ids(articles)
      }).serializable_hash
    }
  end

  # SPA의 마크다운 복사용 API(클라이언트 fetch용). 브라우저의 직접 `/articles/:slug.md` 요청은 `ArticlesController#show`가 응답한다.
  def markdown
    render markdown: Article.kept.friendly.find(params[:id])
  end

  # 라우트 이름은 posts(스펙 경로), 액션은 comments다(PostsController와 혼동 방지).
  def comments
    article = Article.kept.friendly.find(params[:id])
    entries = CommentThread.flatten(article.posts.comments.kept.includes(:article, :tags, :fedipub_actor, { parent: [ :user, :fedipub_actor ] }, user: [ :fedipub_actor, { avatar_attachment: :blob } ]).to_a)
    posts = entries.map(&:comment)
    render json: {
      posts: CommentSerializer.new(posts, params: {
        depths: entries.to_h { |e| [ e.comment.id, e.depth ] },
        liked_ids: Like.liked_ids_for(liker: current_user, likeable_type: "Post", likeable_ids: posts.map(&:id)),
        boosted_ids: Boost.boosted_ids_for(booster: current_user, boostable_type: "Post", boostable_ids: posts.map(&:id)),
        viewer: current_user
      }).serializable_hash,
      can_comment: current_user.present?
    }
  end

  def create
    # 스칼라 url(숫자·불리언 등)은 500 대신 모델 검증(422)으로 보낸다(배열·해시는 params.expect에서 400).
    url = article_params[:url].to_s.strip
    article = Article.new(url:, origin_url: url, user: User.first_bot)

    case Articles::Submission.save_submitted(article, user_id: current_user.id)
    when :created
      current_user.like!(article)
      ArticleJob.perform_later(article.id)
      # 원문을 가져오지 못한 기사는 slug 없이 저장될 수 있다. to_param은 그때 id를 준다(상세 API가 id로도 찾는다).
      render json: { slug: article.to_param, status: "created" }, status: :created
    when :duplicate
      existing = Articles::Submission.existing_for(article)
      return render json: { slug: existing.to_param, status: "exists" } if existing&.kept?

      # 중복 판정의 URL 오류만 안내 문구로 치환하고 다른 검증 오류는 보존한다.
      article.errors.delete(:url, :taken)
      article.errors.delete(:origin_url, :taken)
      article.errors.add(:base, existing ? :discarded_url : :submit_conflict)
      render_article_errors(article)
    when :discarded
      # 폐기된 행의 다른 오류는 보이지 않고 재등록 불가만 알린다.
      render_article_errors(Article.new.tap { |a| a.errors.add(:base, :discarded_url) })
    when :invalid
      # 폼에 없는 origin_url의 검증 항목명을 노출하지 않는다.
      if article.errors.of_kind?(:origin_url, :taken)
        article.errors.delete(:origin_url, :taken)
        article.errors.add(:base, :partial_duplicate)
      end
      render_article_errors(article)
    else
      raise "Unexpected article submission result"
    end
  end

  private
    #: () -> ActionController::Parameters
    def article_params
      # article이 객체가 아니면 ParameterMissing → BaseController가 400으로 답한다.
      params.expect(article: [ :url ])
    end

    #: (Article article) -> void
    def render_article_errors(article)
      render json: {
        error: "validation_failed",
        messages: article.errors.full_messages,
        url_messages: article.errors[:url]
      }, status: :unprocessable_content
    end

    #: () -> void
    def render_create_rate_limited
      render json: { error: "rate_limited", message: I18n.t("posts.rate_limit_exceeded") }, status: :too_many_requests
    end

    # count는 페이지네이션 전 scope의 전체 개수다. without_toast의 select 목록 대신 COUNT(*)를 쓴다.
    def serialize_collection(articles, pagy, scope)
      {
        articles: ArticleSerializer.new(articles, params: {
          liked_ids: liked_article_ids(articles),
          boosted_ids: boosted_article_ids(articles)
        }).serializable_hash,
        pagination: {
          page: pagy.page,
          next_page: pagy.next,
          limit: pagy.limit,
          count: scope.count(:all)
        }
      }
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
end
