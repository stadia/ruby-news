# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 키워드·단계별 검색의 문서·태그 매칭과 CTE 소스 생성 함수.
module Articles
  module SearchMatcher
    # 가나가 들어간 검색어는 korean 사전이 가나를 버리므로 단어별 tsearch/LIKE로 처리한다.
    JAPANESE_KANA_REGEX = /[\p{Hiragana}\p{Katakana}･-ﾟ]/
    TECH_NAME = /\A(?:c(?:\+\+|#)?|java)\z/i
    # 영문·한글 단어는 본문 LIKE를 쓰지 않는다. 다른 단어 내부(perspective의 rspec, 레코드의 코드)만 더하고
    # 평균 2만 자 문서의 재확인에 단어당 0.4~1.5초가 들었다(#1371).
    FTS_ONLY_TOKEN = /\A[A-Za-z0-9\p{Hangul}]+\z/
    LIKE_LITERAL = /[%_\\]/
    # 일부 일치에 필요한 최소 정보량: 기사 20%에 나오는 단어 하나의 IDF. 운영 측정으로 정한 출발점이다(#1369).
    MIN_INFORMATION = Math.log(5).round(4)
    # 서로 다른 순서로 합산한 float8의 정확한 절반은 반올림 오차로 조금 어긋날 수 있다.
    IDF_HALF_TOLERANCE = 1e-9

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
          return [ documents.none, tsquery, query_tag_names(normalized_term) ]
        end

        matches = concepts.reduce(documents) { |scope, names| match_concept(scope, names) }
        tsquery = concept_tsquery(concepts, connection, operator: "&&")
        whole = query_tag_names(normalized_term)
        tag_names = concepts.one? ? (concepts.fetch(0) | whole) : whole
        [ matches, tsquery, tag_names ]
      end

      # 개념별 문서·태그 후보를 UNION ALL로 모은다. concept_hits에는 필드 점수가 아닌 일치 근거만 남긴다.
      # concept 값: 1..n은 각 개념 일치, 0은 별도로 조회한 질의 전체 태그와 다중 개념 제목 구문, NULL은 호출부가 붙이는 벡터 후보.
      # 열 순서: article_id, base_score(태그·구문 상수), concept, tagged, titled, documented(문서 일치).
      #: (Array[Array[String]] concepts, String normalized_term, articles: ActiveRecord::Relation) -> Array[ActiveRecord::Relation]
      def concept_sources(concepts, normalized_term, articles:)
        size = [ concepts.size, 1 ].max
        whole_tag = tag_hits(query_tag_names(normalized_term), articles)
                    .select("#{Articles::SearchRanking::TAG_SCORE * size} AS base_score", "0 AS concept", "TRUE AS tagged", "FALSE AS titled", "FALSE AS documented")
        return [ whole_tag ] if concepts.empty?

        documents = PgSearch::Document.where(searchable_type: "Article")
                                     .joins("INNER JOIN articles ON articles.id = pg_search_documents.searchable_id")
                                     .merge(articles)
        sources = concepts.each_with_index.flat_map do |names, index|
          number = "#{index + 1} AS concept"
          [ match_concept(documents, names).select("searchable_id AS article_id", "NULL::integer AS base_score", number,
                                                  "FALSE AS tagged", "FALSE AS titled", "TRUE AS documented"),
            tag_hits(names, articles).select("#{Articles::SearchRanking::TAG_SCORE} AS base_score", number,
                                             "TRUE AS tagged", "FALSE AS titled", "FALSE AS documented") ]
        end
        sources << title_hits(concepts, articles)
        # 한 개념이면 그 별칭 태그가 이미 후보다. 불용어 제거 전 표기·밑줄 저장 표기가 남을 때만 더한다.
        sources << whole_tag if concepts.size > 1 || (query_tag_names(normalized_term) - concepts.fetch(0)).any?
        sources
      end

      # 제목 구문 일치는 그 자체로 전체 일치 근거다(형태소가 하나로 붙는 Rails8도 후보가 된다). 제목은 짧아 정규식 비용이 작다.
      #: (Array[Array[String]] concepts, ActiveRecord::Relation articles) -> ActiveRecord::Relation
      def title_hits(concepts, articles)
        multi = concepts.size > 1
        articles.where("concat_ws(chr(31), articles.title, articles.title_ko, articles.title_ja) ~* ?",
                       Articles::SearchRanking.phrase_pattern(concepts))
                .reselect("articles.id AS article_id",
                          Arel.sql("CAST(? AS integer) AS base_score", (Articles::SearchRanking::TITLE_SCORE * concepts.size if multi)),
                          multi ? "0 AS concept" : "1 AS concept", "FALSE AS tagged", "TRUE AS titled", "FALSE AS documented")
      end

      # 태그는 공백 표기와 밑줄 저장 표기(claude_code, ruby_4_0)를 함께 찾는다.
      #: (String normalized_term) -> Array[String]
      def query_tag_names(normalized_term)
        [ normalized_term, normalized_term.gsub(/[[:space:].]+/, "_") ].uniq
      end

      # concept_hits(기사·개념당 1행)와 concept_idf(개념별 IDF = ln(N/df))로 단계를 정한다(#1369).
      # tier 2 전체 일치: 모든 개념, 또는 concept=0(질의 전체 태그·제목 구문).
      # tier 1 일부 일치: 일치 IDF 합이 질의 IDF 합(df=0 개념 제외)의 절반 이상이고 MIN_INFORMATION 이상이며
      #   숫자·버전이 아닌 개념이 하나 이상 맞은 경우. 흔한 단어 하나만 맞은 기사를 거른다.
      # tier 0 의미 전용: 벡터 후보만 있거나 키워드 근거가 부족한 벡터 후보.
      # matched는 일치 개념 수(전체 일치는 size), grade는 제목 구문(2) + 질의 전체 태그(1).
      #: (Integer size, ?numeric: Array[Integer]) -> ActiveRecord::Relation
      def tier_hits(size, numeric: [])
        # 값은 모두 바인드로 넘긴다. SQL 조각에 남는 보간은 아래 상수 문자열뿐이다.
        binds = { size:, minimum_information: MIN_INFORMATION, half_tolerance: IDF_HALF_TOLERANCE, numeric: "{#{numeric.join(",")}}" }
        count = "COUNT(concept) FILTER (WHERE concept > 0)"
        idf = "COALESCE(SUM(idf), 0)"
        full = "(BOOL_OR(concept = 0) OR #{count} = :size)"
        partial = "(#{idf} >= (SELECT COALESCE(SUM(idf), 0) FROM concept_idf) * 0.5 - :half_tolerance " \
                  "AND #{idf} >= :minimum_information AND BOOL_OR(concept > 0 AND concept <> ALL(CAST(:numeric AS integer[]))))"
        keyword = "(#{full} OR #{partial})"
        whole_tag = size == 1 ? "tagged AND concept IS NOT NULL" : "tagged AND concept = 0"
        Article.unscoped.from("(SELECT * FROM concept_hits LEFT JOIN concept_idf USING (concept)) AS concept_hits")
               .group(:article_id)
               .having("BOOL_OR(concept IS NULL) OR #{keyword}", binds)
               .select(:article_id,
                       Arel.sql("CASE WHEN #{full} THEN 2 WHEN #{partial} THEN 1 ELSE 0 END AS tier", **binds),
                       Arel.sql("CASE WHEN BOOL_OR(concept = 0) THEN :size WHEN #{keyword} THEN #{count} ELSE 0 END AS matched", **binds),
                       "#{idf} AS idf",
                       "CASE WHEN BOOL_OR(titled) THEN 2 ELSE 0 END + CASE WHEN BOOL_OR(#{whole_tag}) THEN 1 ELSE 0 END AS grade",
                       "ARRAY_AGG(concept ORDER BY concept) AS concepts",
                       "ARRAY_AGG(base_score ORDER BY concept) AS base_scores",
                       "ARRAY_AGG(documented ORDER BY concept) AS documented")
      end

      # 개념별 IDF. N은 호출자 스코프(공개 기사)의 수, df는 개념이 맞은 고유 기사 수다(문서·태그·별칭은 concept_hits에서 한 행).
      #: (ActiveRecord::Relation articles) -> ActiveRecord::Relation
      def concept_idf(articles)
        total = articles.reselect(Arel.sql("COUNT(*)")).to_sql
        Article.unscoped.from("concept_hits").where("concept > 0").group(:concept)
               .select("concept", "LN(GREATEST((#{total}), 1)::float / COUNT(*)) AS idf")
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
        # lower(content)의 gin_bigm_ops 인덱스는 ILIKE가 아닌 LIKE를 지원한다. 가나·한글은 lower로 바뀌지 않는다.
        partial = documents.where("lower(content) LIKE lower(?)", pattern)

        if word.match?(Articles::SearchRanking::VERSION)
          # 4.0은 4.0.10과 맞고 3.4.0·4.05와는 맞지 않는다: 같은 어휘소 또는 "4.0." 접두 어휘소(GIN 인덱스 사용).
          return documents.where(
            "tsvector_content_tsearch @@ (CAST(quote_literal(?) AS tsquery) || CAST(quote_literal(?) || ':*' AS tsquery))",
            word, "#{word}."
          )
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

      # 영문·한글 단어(Rails, 레일즈)와 비-가나 1자는 부분 일치 없이 전문 검색만 쓴다.
      #: (String word) -> bool
      def fts_only?(word)
        return false if word.match?(TECH_NAME) || word.match?(LIKE_LITERAL)

        word.match?(FTS_ONLY_TOKEN) || (word.length == 1 && !word.match?(JAPANESE_KANA_REGEX))
      end

      # korean 설정이 불용어로 버리는 단어(on, to, 그리고)는 빈 tsquery라 AND 조건이면 전체를 0건으로 만든다.
      # 전문 검색만 쓰는 단어가 있을 때만 사전 판정을 위해 한 번 조회한다.
      #: (Array[String] words) -> Array[String]
      def stopwords(words)
        return [] if words.empty?

        Article.connection.select_values(Article.sanitize_sql_array([
          "SELECT word FROM unnest(ARRAY[?]::text[]) AS word WHERE numnode(websearch_to_tsquery('korean', word)) = 0",
          words
        ]))
      end

      #: (Array[String] names, ?ActiveRecord::Relation? articles) -> ActiveRecord::Relation
      def tag_hits(names, articles = nil)
        # 검색 문서의 재색인 없이 태그명 변경과 연결 해제를 반영한다.
        # Articles::Query.tagged와 일관되게 태그의 is_confirmed 여부는 거르지 않는다.
        tags = Tag.where("lower(name) IN (?)", names)
        taggings = ActsAsTaggableOn::Tagging.where(taggable_type: "Article", context: "tags", tag_id: tags.select(:id))
        # 단계 검색은 호출자 스코프(공개 기사)로 좁혀 삭제·미확정 기사의 태그가 df·IDF에 들어가지 않게 한다.
        taggings = taggings.where(taggable_id: articles.reselect(:id)) if articles
        taggings.select("taggable_id AS article_id")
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
