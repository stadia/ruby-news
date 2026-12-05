# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class Api::V1::ArticlesController < Api::V1::BaseController
  include Pagy::Method

  skip_before_action :authenticate_user!, only: %i[index search others tag show similar markdown comments]

  def index
    scope = Articles::Query.index_json
    @pagy, @articles = pagy(:keyset, scope)
    render json: serialize_collection(@articles, @pagy, scope)
  end

  # 후보와 순서는 Rails 검색 화면과 같은 Articles::Search.index_html을 쓴다(관련도 순, 페이지 번호).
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
    entries = CommentThread.flatten(article.posts.comments.kept.includes(:article, :parent, :fedipub_actor, user: { avatar_attachment: :blob }).to_a)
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

  private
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
