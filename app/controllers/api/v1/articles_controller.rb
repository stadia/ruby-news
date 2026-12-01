# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class Api::V1::ArticlesController < Api::V1::BaseController
  include Pagy::Method

  skip_before_action :authenticate_user!, only: %i[index others tag show similar comments]

  def index
    @pagy, @articles = pagy(:keyset, Articles::Query.index_json(params[:search]))
    render json: serialize_collection(@articles, @pagy)
  end

  def others
    @pagy, @articles = pagy(:keyset, Articles::Query.others)
    render json: serialize_collection(@articles, @pagy)
  end

  def tag
    @pagy, @articles = pagy(:keyset, Articles::Query.tagged(params[:keyword].to_s))
    render json: serialize_collection(@articles, @pagy)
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

  # 라우트 이름은 posts(스펙 경로), 액션은 comments다(PostsController와 혼동 방지).
  def comments
    article = Article.kept.friendly.find(params[:id])
    entries = CommentThread.flatten(article.posts.comments.kept.includes(:article, :parent, :fedipub_actor, user: { avatar_attachment: :blob }).to_a)
    posts = entries.map(&:comment)
    render json: {
      posts: CommentSerializer.new(posts, params: {
        depths: entries.to_h { |e| [ e.comment.id, e.depth ] },
        liked_ids: Like.liked_ids_for(liker: current_user, likeable_type: "Post", likeable_ids: posts.map(&:id)),
        boosted_ids: Boost.boosted_ids_for(booster: current_user, boostable_type: "Post", boostable_ids: posts.map(&:id))
      }).serializable_hash
    }
  end

  private
    def serialize_collection(articles, pagy)
      {
        articles: ArticleSerializer.new(articles, params: {
          liked_ids: liked_article_ids(articles),
          boosted_ids: boosted_article_ids(articles)
        }).serializable_hash,
        pagination: {
          page: pagy.page,
          next_page: pagy.next,
          limit: pagy.limit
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
