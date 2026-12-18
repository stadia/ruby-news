# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 키워드·단계별 검색의 문서·태그 매칭과 CTE 소스 생성 함수.
module Articles
  module SearchMatcher
    # 가나가 들어간 검색어는 korean 사전이 가나를 버리므로 단어별 tsearch/LIKE로 처리한다.
    JAPANESE_KANA_REGEX = /[\p{Hiragana}\p{Katakana}･-ﾟ]/
    TECH_NAME = /\A(?:c(?:\+\+|#)?|java)\z/i
    SHORT_ASCII_TOKEN = /\A[A-Za-z0-9]{1,2}\z/
    LIKE_LITERAL = /[%_\\]/
    KOREAN_REGEX = /[가-힣]/

    class << self
      #: (term: String, documents: ActiveRecord::Relation, connection: untyped) -> [ActiveRecord::Relation, String]
      def explicit_query(term:, documents:, connection:)
        tsquery = "websearch_to_tsquery('korean', #{connection.quote(term)})"
        [ documents.where("tsvector_content_tsearch @@ websearch_to_tsquery('korean', ?)", term), tsquery ]
      end

      #: (concepts: Array[Array[String]], normalized_term: String, term: String, documents: ActiveRecord::Relation, connection: untyped) -> [ActiveRecord::Relation, String, Array[String]?]
      def and_query(concepts:, normalized_term:, term:, documents:, connection:)
        if concepts.empty?
          tsquery = "websearch_to_tsquery('korean', #{connection.quote(term)})"
          return [ documents.none, tsquery, [ normalized_term ] ]
        end

        matches = concepts.reduce(documents) { |scope, names| match_concept(scope, names) }
        tsquery = concept_tsquery(concepts, connection, operator: "&&")
        tag_names = concepts.one? ? concepts.first : [ normalized_term ]
        [ matches, tsquery, tag_names ]
      end

      # 개념별 문서·태그 후보를 UNION ALL로 모은다. concept_hits가 (기사, 개념)당 최고점 1건만 남긴다.
      # concept 값: 1..n은 각 개념 일치, 0은 질의 전체와 일치한 태그(n >= 2 또는 n == 0), NULL은 호출부가 붙이는 벡터 후보.
      #: (Array[Array[String]] concepts, String normalized_term, articles: ActiveRecord::Relation) -> Array[ActiveRecord::Relation]
      def concept_sources(concepts, normalized_term, articles:)
        tag_score = "#{Articles::SearchRanking::TAG_SCORE} AS score"
        return [ tag_hits([ normalized_term ]).select(tag_score, "0 AS concept") ] if concepts.empty?

        documents = PgSearch::Document.where(searchable_type: "Article")
                                     .joins("INNER JOIN articles ON articles.id = pg_search_documents.searchable_id")
                                     .merge(articles)
        sources = concepts.each_with_index.flat_map do |names, index|
          number = "#{index + 1} AS concept"
          score = Articles::SearchRanking.field_score(names, normalized_term)
          [ match_concept(documents, names).select("searchable_id AS article_id", score, number),
            tag_hits(names).select(tag_score, number) ]
        end
        sources << tag_hits([ normalized_term ]).select(tag_score, "0 AS concept") if concepts.size > 1
        sources
      end

      # concept_hits(기사·개념당 1행)에서 읽으므로 COUNT(DISTINCT concept) 대신 COUNT(concept)을 사용한다.
      # matched: 전체 일치(size, 또는 concept=0 질의 전체 태그), 일부 일치(ceil(size/2)..size-1),
      # 의미 전용(0: 벡터 후보만 존재하거나 키워드 일치 수가 ceil(size/2) 미만인 벡터 후보).
      #: (Integer size) -> ActiveRecord::Relation
      def tier_hits(size)
        minimum = (size + 1) / 2
        matched = Arel.sql(
          "CASE WHEN BOOL_OR(concept = 0) THEN ? " \
          "WHEN COUNT(concept) >= ? THEN COUNT(concept) ELSE 0 END AS matched",
          size, minimum
        )
        Article.unscoped.from("concept_hits").group(:article_id)
               .having("BOOL_OR(concept IS NULL OR concept = 0) OR COUNT(concept) >= ?", minimum)
               .select(:article_id, Articles::SearchRanking.total_score(size), matched)
      end

      #: (String word) -> String
      def tech_pattern(word)
        "(^|[^a-z0-9_])#{Regexp.escape(word)}($|[^a-z0-9_+#])"
      end

      #: (ActiveRecord::Relation documents, Array[String] names) -> ActiveRecord::Relation
      def match_concept(documents, names)
        return match_word(documents, names.fetch(0)) if names.one?

        active = Articles::SearchAliases.match_names(names)
        bounded, plain = active.partition { |name| Articles::SearchAliases.boundary_pattern(name) }
        branches = []
        if plain.any?
          fts_query = Articles::SearchAliases.websearch_or_query(plain)
          branches << documents.where("tsvector_content_tsearch @@ websearch_to_tsquery('korean', ?)", fts_query)
          # 한국어 별칭은 형태소 분절 차이(예: 레일스 → 레일+스 vs 레+일스)를 content_bigm LIKE로 보완한다.
          plain.each do |name|
            next unless name.match?(KOREAN_REGEX)

            branches << documents.where("content LIKE ?", "%#{Article.sanitize_sql_like(name)}%")
          end
        end
        bounded.each do |name|
          pattern = Articles::SearchAliases.boundary_pattern(name)
          branches << documents.where(
            "tsvector_content_tsearch @@ websearch_to_tsquery('korean', ?) AND content ~* ?", name, pattern
          )
        end
        branches.reduce(&:or)
      end

      #: (ActiveRecord::Relation documents, String word) -> ActiveRecord::Relation
      def match_word(documents, word)
        fts = documents.where("tsvector_content_tsearch @@ websearch_to_tsquery('korean', ?)", word)
        pattern = "%#{Article.sanitize_sql_like(word)}%"
        # 원문과 lower(content)의 gin_bigm_ops 인덱스는 ILIKE가 아닌 LIKE를 지원한다.
        partial = if word.match?(/[A-Za-z]/)
          documents.where("lower(content) LIKE lower(?)", pattern)
        else
          documents.where("content LIKE ?", pattern)
        end

        if word.match?(TECH_NAME)
          # tsearch는 C, C#, C++를 같은 어휘로 만든다. 허용된 기술명만 정규식에 넣는다.
          candidates = word.length == 1 ? fts : partial
          return candidates.where("content ~* ?", tech_pattern(word))
        end
        return partial if word.match?(LIKE_LITERAL)
        return fts if fts_only?(word)

        fts.or(partial)
      end

      # ASCII 2자 이하(AI, Go)와 비-가나 1자는 부분 일치 없이 전문 검색만 쓴다.
      #: (String word) -> bool
      def fts_only?(word)
        return false if word.match?(TECH_NAME) || word.match?(LIKE_LITERAL)

        word.match?(SHORT_ASCII_TOKEN) || (word.length == 1 && !word.match?(JAPANESE_KANA_REGEX))
      end

      # korean 설정이 불용어로 버리는 단어(on, to)는 빈 tsquery라 AND 조건이면 전체를 0건으로 만든다.
      # 전문 검색만 쓰는 단어가 있을 때만 사전 판정을 위해 한 번 조회한다.
      #: (Array[String] words) -> Array[String]
      def stopwords(words)
        return [] if words.empty?

        Article.connection.select_values(Article.sanitize_sql_array([
          "SELECT word FROM unnest(ARRAY[?]::text[]) AS word WHERE numnode(websearch_to_tsquery('korean', word)) = 0",
          words
        ]))
      end

      #: (Array[String] names) -> ActiveRecord::Relation
      def tag_hits(names)
        # 검색 문서의 재색인 없이 태그명 변경과 연결 해제를 반영한다.
        # Articles::Query.tagged와 일관되게 태그의 is_confirmed 여부는 거르지 않는다.
        tags = Tag.where("lower(name) IN (?)", names)
        ActsAsTaggableOn::Tagging.where(taggable_type: "Article", context: "tags", tag_id: tags.select(:id))
                                 .select("taggable_id AS article_id")
      end

      private

      # 별칭으로만 일치한 문서도 순위 점수를 받도록 개념별 OR tsquery를 operator(&& 또는 ||)로 결합한다.
      #: (Array[Array[String]] concepts, untyped connection, operator: String) -> String
      def concept_tsquery(concepts, connection, operator:)
        parts = concepts.map do |names|
          query = names.one? ? names.fetch(0) : Articles::SearchAliases.websearch_or_query(Articles::SearchAliases.match_names(names))
          "websearch_to_tsquery('korean', #{connection.quote(query)})"
        end
        parts.one? ? parts.fetch(0) : "(#{parts.join(" #{operator} ")})"
      end
    end
  end
end
