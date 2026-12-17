# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# Article의 전문 검색 스코프. 검색 문서(pg_search_documents)는 Article의 multisearchable이 만든다.
module Articles
  module Searchable
    extend ActiveSupport::Concern

    # 가나가 들어간 검색어만 LIKE 분기를 탄다(아래 full_text_search_for).
    JAPANESE_KANA_REGEX = /[\p{Hiragana}\p{Katakana}･-ﾟ]/
    # 중복 제거 전 입력 토큰 수를 제한해 긴 입력의 파싱과 SQL 조건 수를 제한한다.
    JAPANESE_SEARCH_MAX_TERMS = 10

    included do
      # 하이브리드 전문 검색:
      #   1) tsvector_content_tsearch(textsearch_ko, 'korean') — 한국어 형태소 + 한자
      #   2) content LIKE(pg_bigm) — 한국어 사전이 못 잡는 일본어 가나(かな) 폴백
      #
      # LIKE 분기는 content 컬럼 detoast + bigm 인덱스 recheck 비용이 커서
      # (production 측정 시 150~250ms) term 에 가나가 포함된 경우에만 활성화한다.
      # 영/한 term 은 tsvector 분기만 탄 뒤 일치 문서를 기사별 최고 ts_rank 로 집계한다.
      # LIKE 는 gin_bigm_ops 인덱스를 타지만 ILIKE 는 타지 않으므로 LIKE 를 사용한다.
      scope :full_text_search_for, ->(term, ranked_ids: []) do
        term = term.to_s.strip
        next none if term.blank?

        tsquery = "websearch_to_tsquery('korean', #{connection.quote(term)})"
        results = PgSearch::Document.where(searchable_type: "Article")
        if term.match?(JAPANESE_KANA_REGEX)
          # +2는 선행 전각 공백의 빈 요소와 상한 초과 감지용 토큰을 확보한다.
          terms = term.split(/[[:space:]]+/, JAPANESE_SEARCH_MAX_TERMS + 2).reject(&:empty?)
          next in_order_of(:id, ranked_ids) if terms.size > JAPANESE_SEARCH_MAX_TERMS

          # korean 사전이 가나를 버리므로 전체 tsquery와 OR하면 혼합 검색이 일부 단어만으로 일치한다.
          # 단어별 tsearch/LIKE를 AND로 연결한다. 가나 경로는 OR·제외·구문 검색 문법을 지원하지 않는다.
          terms.uniq.each do |word|
            results = results.where(
              "pg_search_documents.tsvector_content_tsearch @@ websearch_to_tsquery('korean', :word) " \
                "OR pg_search_documents.content LIKE :pattern",
              word: word, pattern: "%#{sanitize_sql_like(word)}%"
            )
          end
        else
          results = results.where("pg_search_documents.tsvector_content_tsearch @@ #{tsquery}")
        end

        # 문서가 여러 개여도 기사당 한 행만 남겨 후보 수와 페이지 경계를 일치시킨다.
        hits = results.group(:searchable_id).select(
          "searchable_id AS article_id", "MAX(ts_rank(tsvector_content_tsearch, #{tsquery})) AS score"
        )
        if ranked_ids.any?
          # 전문 검색의 인덱스 조건과 문서가 없는 벡터 후보를 분리해 UNION ALL로 합친다.
          head = where(id: ranked_ids).reorder(nil).reselect("articles.id AS article_id, NULL::real AS score")
          hits = [ head, hits.where.not(searchable_id: ranked_ids) ]
        end
        scope = with(search_hits: hits).joins(:search_hits)
        scope = scope.in_order_of(:id, ranked_ids, filter: false) if ranked_ids.any?
        scope.order("search_hits.score DESC", created_at: :desc, id: :desc)
      end
    end
  end
end
