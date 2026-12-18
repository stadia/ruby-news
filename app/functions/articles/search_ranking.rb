# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  module SearchRanking
    TAG_SCORE = 90

    class << self
      # 후보로 좁힌 기사에만 적용한다. 번역·별칭·본문 반복 횟수가 아니라 가장 강한 필드 하나를 쓴다.
      #: (Array[String] names, String pattern, String? stem) -> Arel::Nodes::BoundSqlLiteral
      def document_score(names, pattern, stem)
        Arel.sql(<<~SQL.squish, names:, pattern:, stem:)
          CASE
            WHEN lower(btrim(articles.title)) IN (:names)
              OR lower(btrim(articles.title_ko)) IN (:names)
              OR lower(btrim(articles.title_ja)) IN (:names) THEN 100
            WHEN concat_ws(chr(31), title, title_ko, title_ja) ~* :pattern THEN 80
            WHEN to_tsvector('korean', concat_ws(chr(31), title, title_ko, title_ja))
              @@ websearch_to_tsquery('korean', :stem) THEN 70
            WHEN concat_ws(chr(31), summary_key, summary_key_ja) ~* :pattern THEN 50
            WHEN concat_ws(chr(31), summary_body, summary_body_ja,
              jsonb_path_query_array(summary_detail, '$.*'), jsonb_path_query_array(summary_detail_ja, '$.*'))
              ~* :pattern THEN 30
            ELSE 15
          END AS score
        SQL
      end

      # 질의 전체와 일치한 태그(개념 0)는 각 개념의 점수 합과 비교하며 중복 가산하지 않는다.
      #: (Integer size) -> Arel::Nodes::BoundSqlLiteral
      def total_score(size)
        Arel.sql(
          "GREATEST(SUM(score) FILTER (WHERE concept > 0), MAX(score) FILTER (WHERE concept = 0) * ?) AS score",
          size
        )
      end
    end
  end
end
