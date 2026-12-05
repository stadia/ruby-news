# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 홈(/) 화면 데이터. 선정 규칙은 홈 셸 meta(SpaMeta#spa_home_meta)와 같은 HomeFeed를 쓴다.
# HTTP 캐시 헤더는 의도적으로 붙이지 않는다(기존 기사 API와 동일):
# 비로그인 응답에 공개 캐시를 걸면 로그인 직후에도 브라우저 캐시의 liked=false 응답이 나올 수 있다.
class Api::V1::HomeController < Api::V1::BaseController
  skip_before_action :authenticate_user!

  def show
    featured = HomeFeed.featured
    articles = HomeFeed.latest(excluding: featured.map(&:id))
    params_for_articles = liked_boosted_params(featured + articles)

    render json: {
      featured: FeaturedArticleSerializer.new(featured, params: params_for_articles).serializable_hash,
      articles: ArticleSerializer.new(articles, params: params_for_articles).serializable_hash,
      recent_comments: HomeFeed.recent_comments.map { |comment| comment_json(comment) }
    }
  end

  private

  #: (Array[Article]) -> Hash[Symbol, untyped]
  def liked_boosted_params(articles)
    ids = articles.map(&:id)
    {
      liked_ids: Like.liked_ids_for(liker: current_user, likeable_type: "Article", likeable_ids: ids),
      boosted_ids: Boost.boosted_ids_for(booster: current_user, boostable_type: "Article", boostable_ids: ids)
    }
  end

  # 링크는 백엔드 고유 경로라 SPA가 만들지 않고 계약 필드로 받는다.
  #: (Post) -> Hash[Symbol, untyped]
  def comment_json(comment)
    {
      id: comment.id,
      excerpt: CGI.unescapeHTML(ActionController::Base.helpers.strip_tags(comment.body.to_s)).squish.truncate(80),
      created_at: comment.created_at,
      author_name: comment.author_name,
      author_host: comment.author_host,
      author_avatar_url: comment.user&.avatar_url || comment.fedipub_actor&.extensions&.dig("icon", "url"),
      article_url: article_path(comment.article)
    }
  end
end
