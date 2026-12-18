# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  module Search
    # 검색 화면 조합 결과. 모듈명 Search 안에서 `Index`는 "검색 인덱스(데이터 구조)"로
    # 오독되므로 IndexResult로 명명한다.
    # 불변식: suggestions는 전체 검색 결과(pagy.count)가 0이고 search가 존재할 때만 비-빈이다.
    # 멤버 타입: sorbet/rbi/shims/data_definitions.rbi
    IndexResult = Data.define(:pagy, :articles, :suggestions)
    MAX_PAGE = 4_294_967_295

    class << self
      #: (search: String?, page: untyped) -> IndexResult
      def index_html(search:, page:)
        page = page_number(page)
        limit = Pagy::OPTIONS.fetch(:limit)
        scope = Articles::Query.index_html(search)
        # 좁은 행(articles.id)에서만 COUNT(*) OVER ()를 계산해 WindowAgg tuplestore 메모리·디스크 스필을 줄인다.
        rows = scope.except(:includes, :preload).limit(limit).offset((page - 1) * limit)
                    .pluck(Arel.sql("articles.id"), Arel.sql("COUNT(*) OVER ()"))
        first_row = rows.first
        if first_row.nil?
          articles = []
          count = page == 1 ? 0 : scope.count(:all)
        else
          ids = rows.map { |row| row.fetch(0) }
          count = Integer(first_row.fetch(1))
          articles = Article.where(id: ids).without_toast
                            .includes(*Articles::Query::DEFAULT_INCLUDES)
                            .in_order_of(:id, ids).to_a
        end
        pagy = Pagy::Offset.new(count:, page:, limit:)
        suggestions = count.zero? && search.present? ? suggest(search) : []

        IndexResult.new(pagy:, articles:, suggestions:)
      end

      # SPA 검색 셸의 ItemList 전용: 전체 건수·추천·연관 선로딩 없이 해당 페이지 기사만 조회한다.
      # 범위 밖 페이지에서 크롤러가 버려질 COUNT를 유발하거나 WindowAgg가 전체 후보를 버퍼링하지 않는다.
      #: (search: String?, page: untyped) -> Array[Article]
      def page_articles(search:, page:)
        page = page_number(page)
        limit = Pagy::OPTIONS.fetch(:limit)
        Articles::Query.index_html(search)
                       .except(:includes, :preload).reselect(:id, :slug)
                       .limit(limit).offset((page - 1) * limit).to_a
      end

      # SPA parse_page와 같은 규칙으로 API와 셸 모두 양의 u32만 허용한다.
      #: (untyped raw) -> Integer
      def page_number(raw)
        return 1 unless raw.is_a?(Integer) || (raw.is_a?(String) && raw.match?(/\A\+?\d+\z/))

        page = raw.to_i
        page.between?(1, MAX_PAGE) ? page : 1
      end
      private :page_number

      # ── cosine_similarity ──────────────────────────────────────
      #: (Array[Float]? a, Array[Float]? b) -> Float
      def cosine_similarity(a, b)
        return 0.0 if a.blank? || b.blank? || a.size != b.size

        dot = 0.0
        norm_a = 0.0
        norm_b = 0.0
        # 고차원(3072) 벡터에서 블록 호출 오버헤드를 피하려 while 루프 사용.
        # .to_f 는 정수 등 비-Float 입력에도 안전하도록 유지한다(범용 유틸).
        i = 0
        len = a.size
        while i < len
          av = a[i].to_f
          bv = b[i].to_f
          dot += av * bv
          norm_a += av * av
          norm_b += bv * bv
          i += 1
        end
        return 0.0 if norm_a.zero? || norm_b.zero?

        dot / (Math.sqrt(norm_a) * Math.sqrt(norm_b))
      end

      # ── fuse (Reciprocal Rank Fusion) ──────────────────────────
      DEFAULT_K = 60

      # 여러 순위 ID 리스트를 RRF 점수로 병합한다. 점수 정규화 없이 순위만 사용한다.
      # score(id) = Σ_over_lists 1.0 / (k + rank), rank는 0부터.
      #: (Array[Array[Integer]] ranked_lists, ?k: Integer) -> Array[Integer]
      def fuse(ranked_lists, k: DEFAULT_K)
        scores = Hash.new(0.0)
        first_seen = {}
        order = 0

        ranked_lists.each do |list|
          next if list.blank?

          list.each_with_index do |id, rank|
            scores[id] += 1.0 / (k + rank)
            unless first_seen.key?(id)
              first_seen[id] = order
              order += 1
            end
          end
        end

        scores.keys.sort_by { |id| [ -scores[id], first_seen[id] ] }
      end

      # ── rerank (Maximal Marginal Relevance) ────────────────────
      # 관련도(쿼리 유사도)와 다양성(선택된 후보와의 비유사도)의 균형으로 재순위한다.
      # 매 단계 argmax: λ·cos(query, d) − (1−λ)·max_{s∈selected} cos(d, s)
      #: (query_vector: Array[Float], candidates: Array[Hash[Symbol, untyped]], lambda: Float, limit: Integer) -> Array[untyped]
      def rerank(query_vector:, candidates:, lambda:, limit:)
        remaining = candidates.dup
        selected = []
        # 선택된 후보들과의 최대 코사인 유사도(diversity penalty)를 incremental 하게 유지한다.
        # 매 단계 새로 선택된 후보 1개와의 유사도만 비교하면 되어 O(K·N)으로 동작한다.
        penalties = {}
        query_sim = query_similarities(query_vector, remaining)

        until remaining.empty? || selected.size >= limit
          best = selected.empty? ? most_relevant(remaining, query_sim) : best_mmr(remaining, query_sim, penalties, lambda)

          # `break`, not `next`: neither `remaining` nor `selected` has been
          # touched at this point, so `next` would re-enter the loop with the
          # condition unchanged and spin forever on a live search request.
          # `max_by` on a non-empty array always returns an element, so this
          # cannot fire today -- the point is that it stays harmless if it ever
          # does.
          break unless best

          selected << best
          remaining.delete(best)
          update_penalties(penalties, remaining, best)
        end

        selected.map { |c| c[:id] }
      end

      # ── suggest (pg_bigm 유사도 검색어 제안) ─────────
      # 결과가 0건일 때 공개 기사의 제목과 태그 중 검색어와 bigram 유사도가 높은 것을 제안한다.
      # 본문(평균 2만 자)과 짧은 검색어는 유사도가 0.1에도 못 미쳐 비교 대상을 짧은 문자열로 한정한다.
      SUGGEST_MIN_SIMILARITY = 0.3

      #: (String query, ?limit: Integer) -> Array[String]
      def suggest(query, limit: 5)
        return [] if query.blank?

        ApplicationRecord.transaction(requires_new: true) { ranked_suggestions(query.downcase, limit) }
      rescue ActiveRecord::StatementInvalid => e
        # 제안은 부가 기능이라 검색 화면을 깨뜨리지 않되, 확장 누락 같은 고장이 숨지 않게 보고한다.
        Rails.error.report(e, handled: true)
        []
      end

      private

      # 제목·태그 후보를 합친 뒤 대소문자를 무시한 라벨마다 최고 점수 행 하나만 남기고 상한을 적용한다.
      # 중복을 상한 뒤에 빼면 같은 제목 여러 건이 자리를 채워 다음 고유 후보가 빠진다.
      # 동점은 라벨 순으로 고정해 상한 경계와 제안 순서가 요청마다 바뀌지 않게 한다.
      #: (String needle, Integer limit) -> Array[String]
      def ranked_suggestions(needle, limit)
        candidates = "(#{title_candidates(needle).to_sql}) UNION ALL (#{tag_candidates(needle).to_sql})"
        best = "SELECT DISTINCT ON (lower(label)) label, similarity FROM (#{candidates}) candidates " \
               "WHERE similarity >= :min AND btrim(label) <> '' ORDER BY lower(label), similarity DESC, label"
        sql = ActiveRecord::Base.sanitize_sql_array([
          "SELECT label FROM (#{best}) best ORDER BY similarity DESC, lower(label), label LIMIT :limit",
          { min: SUGGEST_MIN_SIMILARITY, limit: Integer(limit) }
        ])
        ApplicationRecord.connection.select_values(sql)
      end

      # 라벨은 SPA가 보여 주는 display_title과 같은 규칙을 따른다(ja: title_ja → title_ko → title, 그 외: title_ko → title).
      #: (String needle) -> ActiveRecord::Relation
      def title_candidates(needle)
        label = if I18n.locale == :ja
          "COALESCE(NULLIF(articles.title_ja, ''), NULLIF(articles.title_ko, ''), articles.title)"
        else
          "COALESCE(NULLIF(articles.title_ko, ''), articles.title)"
        end
        similarity = ActiveRecord::Base.sanitize_sql_array([
          "GREATEST(bigm_similarity(lower(articles.title), :q), bigm_similarity(lower(articles.title_ko), :q), " \
          "bigm_similarity(lower(articles.title_ja), :q))", { q: needle }
        ])
        Article.kept.confirmed.reselect("#{label} AS label", "#{similarity} AS similarity")
      end

      # 태그는 밑줄로 저장되지만(turbo_native) 검색은 공백 표기도 찾으므로 공백으로 바꿔 비교·제안한다.
      #: (String needle) -> ActiveRecord::Relation
      def tag_candidates(needle)
        label = "replace(tags.name, '_', ' ')"
        similarity = ActiveRecord::Base.sanitize_sql_array([ "bigm_similarity(lower(#{label}), ?)", needle ])
        taggings = ActsAsTaggableOn::Tagging.where(taggable_type: "Article", context: "tags",
                                                   taggable_id: Article.kept.confirmed.select(:id))
        Tag.where(id: taggings.select(:tag_id)).select("#{label} AS label", "#{similarity} AS similarity")
      end

      #: (Array[Float] query_vector, Array[Hash[Symbol, untyped]] candidates) -> Hash[untyped, Float]
      def query_similarities(query_vector, candidates)
        candidates.to_h { |c| [ c[:id], cosine_similarity(query_vector, c[:vector]) ] }
      end

      # 첫 후보는 비교할 선택 후보가 없어 쿼리 유사도만 본다. query_sim은 remaining 전체로
      # 미리 만들어 두므로 fetch로 nil 불가를 타입 수준에서 보장한다.
      #: (Array[Hash[Symbol, untyped]] remaining, Hash[untyped, Float] query_sim) -> Hash[Symbol, untyped]?
      def most_relevant(remaining, query_sim)
        remaining.max_by { |c| query_sim.fetch(c[:id]) }
      end

      # 동점이면 다양성(낮은 diversity penalty)을 우선한다.
      #: (Array[Hash[Symbol, untyped]] remaining, Hash[untyped, Float] query_sim, Hash[untyped, Float] penalties, Float lambda) -> Hash[Symbol, untyped]?
      def best_mmr(remaining, query_sim, penalties, lambda)
        remaining.max_by do |c|
          # 첫 선택 뒤에는 update_penalties가 남은 후보 전부의 값을 채워 둔다.
          penalty = penalties.fetch(c[:id])
          [ (lambda * query_sim.fetch(c[:id])) - ((1 - lambda) * penalty), -penalty ]
        end
      end

      # 남은 후보마다 방금 선택한 후보와의 유사도로 최대 유사도를 갱신한다.
      #: (Hash[untyped, Float] penalties, Array[Hash[Symbol, untyped]] remaining, Hash[Symbol, untyped] best) -> void
      def update_penalties(penalties, remaining, best)
        remaining.each do |c|
          sim = cosine_similarity(c[:vector], best[:vector])
          current = penalties[c[:id]]
          penalties[c[:id]] = current && current > sim ? current : sim
        end
      end
    end
  end
end
