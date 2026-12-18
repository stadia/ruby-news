# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  module SearchRanking
    TAG_SCORE = 90
    ASCII_WORD = /\A[A-Za-z0-9]+\z/
    PURE_LEXEME = /\A[[:alnum:]]+\z/

    class << self
      # 등록 별칭 그룹·기술명(TECH_NAME)·기호 포함 단어는 형태소 분절로 경계가 무너지거나 오탐이 생기므로
      # 제목 형태소(70점) 가점을 생략한다. ASCII 영숫자 단어는 다른 단어 내부 오탐을 막도록 경계 패턴을 쓴다.
      #: (Array[String] names, String normalized_term) -> Arel::Nodes::BoundSqlLiteral
      def field_score(names, normalized_term)
        word = names.fetch(0)
        if names.size > 1
          pattern = names.map { |name| alias_pattern(name) }.join("|")
        elsif word.match?(Articles::SearchMatcher::TECH_NAME)
          pattern = Articles::SearchMatcher.tech_pattern(word)
        else
          pattern = word.match?(ASCII_WORD) ? word_boundary_pattern(word) : Regexp.escape(word)
          stem = word if word.match?(PURE_LEXEME)
        end
        # 개별 개념뿐 아니라 정규화된 검색어 전체와 같은 제목도 정확 일치(100점)로 본다.
        document_score(names | [ normalized_term ], pattern, stem)
      end

      #: (String name) -> String
      def alias_pattern(name)
        Articles::SearchAliases.boundary_pattern(name) || word_boundary_pattern(name)
      end

      #: (String word) -> String
      def word_boundary_pattern(word)
        literal = word.split.map { |part| Regexp.escape(part) }.join("[[:space:]]+")
        "(?<![a-z0-9_])#{literal}(?![a-z0-9_])"
      end

      # 후보로 좁힌 기사에만 적용한다. 번역·별칭·본문 반복 횟수가 아니라 가장 강한 필드 하나를 쓴다.
      # jsonb 요약 필드는 jsonb_path_query + #>> '{}'로 원문 텍스트를 풀어 줄바꿈 경계가 유지되게 한다.
      #: (Array[String] names, String pattern, String? stem) -> Arel::Nodes::BoundSqlLiteral
      def document_score(names, pattern, stem)
        Arel.sql(<<~SQL.squish, names:, pattern:, stem:)
          CASE
            WHEN lower(btrim(articles.title)) IN (:names)
              OR lower(btrim(articles.title_ko)) IN (:names)
              OR lower(btrim(articles.title_ja)) IN (:names) THEN 100
            WHEN concat_ws(chr(31), articles.title, articles.title_ko, articles.title_ja) ~* :pattern THEN 80
            WHEN to_tsvector('korean', concat_ws(chr(31), articles.title, articles.title_ko, articles.title_ja))
              @@ websearch_to_tsquery('korean', :stem) THEN 70
            WHEN concat_ws(chr(31),
              (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(articles.summary_key, '$[*]') AS v),
              (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(articles.summary_key_ja, '$[*]') AS v))
              ~* :pattern THEN 50
            WHEN concat_ws(chr(31), articles.summary_body, articles.summary_body_ja,
              (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(articles.summary_detail, '$.*') AS v),
              (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(articles.summary_detail_ja, '$.*') AS v))
              ~* :pattern THEN 30
            ELSE 15
          END AS score
        SQL
      end

      # 질의 전체와 일치한 태그(개념 0)는 각 개념의 점수 합과 비교하며 중복 가산하지 않는다.
      # 키워드 임계(ceil(size/2)) 미만으로 의미 전용 단계에 내려간 기사는 점수를 NULL로 둔다.
      #: (Integer size) -> Arel::Nodes::BoundSqlLiteral
      def total_score(size)
        minimum = (size + 1) / 2
        Arel.sql(
          "CASE WHEN BOOL_OR(concept = 0) OR COUNT(concept) >= ? THEN " \
          "GREATEST(SUM(score) FILTER (WHERE concept > 0), CASE WHEN BOOL_OR(concept = 0) THEN CAST(? AS bigint) END) " \
          "END AS score",
          minimum, TAG_SCORE * size
        )
      end
    end
  end
end
