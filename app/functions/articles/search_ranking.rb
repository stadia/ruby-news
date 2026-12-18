# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  module SearchRanking
    TAG_SCORE = 90
    TITLE_SCORE = 80
    ASCII_WORD = /\A[A-Za-z0-9]+\z/
    PURE_LEXEME = /\A[[:alnum:]]+\z/
    VERSION = /\A[0-9]+(?:\.[0-9]+)*\z/
    # 버전 뒤에는 하위 버전(.1)·구분자·조사만 허용한다. 8단계·8가지·18·80은 다른 말이다(#1369).
    VERSION_END = "(?:\\.[0-9]+)*(?=$|[^0-9a-z_.가-힣]|\\.(?![0-9])|" \
                  "(?:의|에서|에|은|는|이|가|을|를|으로|로|과|와|도|부터|까지)(?![가-힣]))"
    WORD_START = "(?<![0-9a-z_.])"

    class << self
      # 등록 별칭 그룹·기술명(TECH_NAME)·기호 포함 단어는 형태소 분절로 경계가 무너지거나 오탐이 생기므로
      # 제목 형태소(70점) 가점을 생략한다. ASCII 영숫자 단어는 다른 단어 내부 오탐을 막도록 경계 패턴을 쓴다.
      #: (Array[String] names, String normalized_term) -> Arel::Nodes::BoundSqlLiteral
      def field_score(names, normalized_term)
        word = names.fetch(0)
        plain = names.one? && !word.match?(Articles::SearchMatcher::TECH_NAME) && !word.match?(VERSION)
        stem = word if plain && word.match?(PURE_LEXEME)
        # 개별 개념뿐 아니라 정규화된 검색어 전체와 같은 제목도 정확 일치(100점)로 본다.
        document_score(names | [ normalized_term ], concept_pattern(names), stem)
      end

      #: (Array[String] names) -> String
      def concept_pattern(names)
        word = names.fetch(0)
        return names.map { |name| alias_pattern(name) }.join("|") if names.size > 1
        return Articles::SearchMatcher.tech_pattern(word) if word.match?(Articles::SearchMatcher::TECH_NAME)
        return "#{WORD_START}#{Regexp.escape(word)}#{VERSION_END}" if word.match?(VERSION)

        word.match?(ASCII_WORD) ? word_boundary_pattern(word) : Regexp.escape(word)
      end

      # 제목 구문: 모든 개념이 질의 순서대로 구분자(공백·_·-)를 두고 나온다(Rails 8, Rails_8, Rails 8.1).
      # 구분자 생략은 이름+버전(Rails8)만 허용한다(HotwireNative·12를 Hotwire Native·1 2로 보지 않는다).
      # 태그와 제목의 단어를 합쳐 구문으로 보지 않도록 제목 정규식 하나로 판정한다.
      #: (Array[Array[String]] concepts) -> String
      def phrase_pattern(concepts)
        return concept_pattern(concepts.fetch(0)) if concepts.one?

        versions = concepts.map { |names| names.fetch(0).match?(VERSION) }
        cores = concepts.zip(versions).map do |names, version|
          next "#{Regexp.escape(names.fetch(0))}(?:\\.[0-9]+)*" if version

          "(?:#{names.map { |name| name.split.map { |part| Regexp.escape(part) }.join("[[:space:]_-]+") }.join("|")})"
        end
        joined = cores.each_with_index.map do |core, index|
          next core if index.zero?

          (versions.fetch(index) ^ versions.fetch(index - 1) ? "[[:space:]_-]*" : "[[:space:]_-]+") + core
        end
        # 끝 경계는 tech_pattern처럼 +·#도 막아 Modern C가 Modern C++에 붙지 않게 한다.
        ending = versions.fetch(-1) ? VERSION_END : "(?![0-9a-z_+#])"
        "#{WORD_START}#{joined.join}#{ending}"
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
          END
        SQL
      end

      # 자격을 통과한 기사만 점수화한다. 기사당 최대 개념 수+2개의 근거를 풀므로 concept_hits를
      # 기사마다 다시 스캔하지 않는다. search_hits는 한 번만 참조되는 CTE라 count(:all)에서는
      # PostgreSQL이 이 출력 표현식(요약 JSONB/제목 점수 포함)을 제거할 수 있다.
      #: (Array[Array[String]] concepts, String normalized_term) -> ActiveRecord::Relation
      def ranked_hits(concepts, normalized_term)
        scores = concepts.map { |names| field_score(names, normalized_term) }
        branches = scores.each_index.map { |index| "WHEN #{index + 1} THEN ?" }
        document_score = scores.empty? ? Arel.sql("NULL::integer") : Arel.sql("CASE evidence.concept #{branches.join(" ")} END", *scores)
        Article.unscoped.from("qualified_hits").select(
          "qualified_hits.article_id", "qualified_hits.tier", "qualified_hits.matched", "qualified_hits.idf", "qualified_hits.grade",
          Arel.sql(<<~SQL.squish, document_score)
            CASE WHEN qualified_hits.tier > 0 THEN (
              SELECT GREATEST(SUM(score) FILTER (WHERE concept > 0), MAX(score) FILTER (WHERE concept = 0))
              FROM (
                SELECT evidence.concept,
                       GREATEST(evidence.base_score, CASE WHEN evidence.documented THEN ? END) AS score
                FROM articles
                CROSS JOIN unnest(qualified_hits.concepts, qualified_hits.base_scores, qualified_hits.documented)
                  AS evidence(concept, base_score, documented)
                WHERE articles.id = qualified_hits.article_id
              ) AS scores
            ) END AS score
          SQL
        )
      end
    end
  end
end
