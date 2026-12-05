# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 홈(/)의 대표 기사·최신 기사·최근 댓글 선정 규칙. 홈 API(Api::V1::HomeController)와 홈 셸 meta(SpaMeta)가 함께 쓴다.
module HomeFeed
  FEATURED_LIMIT = 3
  LATEST_MIN = 9

  class << self
    # 최근 48시간 기사 중 반응 있는 기사를 먼저, 모자라면 최신 기사로 채운 대표 기사.
    #: () -> Array[Article]
    def featured
      scope = article_scope.without_toast.where(created_at: 48.hours.ago...)
      articles = primary_featured(scope)
      articles.concat(fallback_featured(scope, articles)) if articles.size < FEATURED_LIMIT

      articles.sort_by { [ -it.likers_count, -it.boosters_count, -it.posts_count, -it.published_at.to_i, -it.created_at.to_i, -it.id ] }
    end

    # 대표 기사를 뺀 최신 기사. 24시간 기사가 9개 미만이면 최신 9개, 아니면 24시간 전체.
    # 개수는 without_toast 없이 세고, 조회할 때만 without_toast를 붙인다.
    #: (excluding: Array[Integer]) -> Array[Article]
    def latest(excluding:)
      remaining = article_scope.where.not(id: excluding)
      cutoff = 24.hours.ago
      articles = if remaining.where(created_at: cutoff...).count < LATEST_MIN
        remaining.without_toast.order(created_at: :desc, id: :desc).limit(LATEST_MIN)
      else
        remaining.without_toast.where(created_at: cutoff...).order(created_at: :desc, id: :desc)
      end

      articles.sort_by { [ -it.published_at.to_i, -it.id ] }
    end

    # 삭제되지 않은 기사에 달린 최신 댓글 10개.
    #: () -> Array[Post]
    def recent_comments
      Post.comments.kept
        .joins(:article)
        .preload(:article, :fedipub_actor, user: { avatar_attachment: :blob })
        .where(article: { deleted_at: nil })
        .order(created_at: :desc, id: :desc)
        .limit(10)
        .to_a
    end

    private

    #: () -> Article::PrivateRelation
    def article_scope
      Article.includes(:user, :site, :tags).with_attached_thumbnail.kept.confirmed.related
    end

    #: (Article::PrivateRelation) -> Array[Article]
    def primary_featured(scope)
      scope
        .where("likers_count > ? OR posts_count > ? OR boosters_count > ?", 0, 0, 0)
        .order(likers_count: :desc, posts_count: :desc, boosters_count: :desc, created_at: :desc, id: :desc)
        .limit(FEATURED_LIMIT)
        .to_a
    end

    #: (Article::PrivateRelation, Array[Article]) -> Array[Article]
    def fallback_featured(scope, picked)
      scope
        .where.not(id: picked.map(&:id))
        .order(published_at: :desc, created_at: :desc, id: :desc)
        .limit(FEATURED_LIMIT - picked.size)
        .to_a
    end
  end
end
