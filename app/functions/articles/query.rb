# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  module Query
    extend FunctionLogger

    DEFAULT_INCLUDES = %i[user site tags thumbnail_attachment].freeze

    class << self
      def index_html(search = nil)
        return html_candidate_scope(search) if search.present?

        related_scope.where.not(id: excluded_related_article_ids(base_scope.related))
                     .order(published_at: :desc)
      end

      def index_json
        # HTML 목록(index_html)처럼 홈에 먼저 나오는 최근 관련 기사를 뺀다.
        related_scope.where.not(id: excluded_related_article_ids(base_scope.related))
                     .order(published_at: :desc, id: :desc)
      end

      def others
        others_scope.unrelated.order(published_at: :desc, id: :desc)
      end

      def tagged(keyword)
        others_scope.tagged_with(keyword, on: :tags).order(published_at: :desc, id: :desc)
      end

      private

      def related_scope
        base_scope.related.includes(*DEFAULT_INCLUDES).without_toast
      end

      def html_candidate_scope(search)
        # RRF 대상만 두 후보 풀 크기로 제한한다. 전체 건수와 페이지 경계는 DB가 결정한다.
        pool = Articles::HybridSearch::CANDIDATE_POOL
        ids = Articles::HybridSearch.run(query: search, limit: 2 * pool)
        # 전문 후보는 필터에서 탈락하지 않아 ids.size < pool이면 전문 풀이 차지 않았음이 보장된다.
        # 역은 성립하지 않는다(벡터 후보만으로 pool 이상이면 꼬리가 비어도 아래 경로를 탄다).
        scope = base_scope.includes(*DEFAULT_INCLUDES).without_toast
        return scope.in_order_of(:id, ids) if ids.size < pool

        scope.full_text_search_for(search, ranked_ids: ids)
      end

      def excluded_related_article_ids(scope)
        recent_ids = scope.where(created_at: 24.hours.ago...).order(created_at: :desc).pluck(:id)
        return recent_ids if recent_ids.size >= 9

        scope.order(created_at: :desc).limit(9).pluck(:id)
      end

      def others_scope
        base_scope.includes(*DEFAULT_INCLUDES).without_toast
      end

      def base_scope
        Article.kept.confirmed
      end
    end
  end
end
