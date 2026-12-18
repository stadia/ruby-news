# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# Article의 키워드 검색 스코프. 검색 문서(pg_search_documents)는 Article의 multisearchable이 만든다.
module Articles
  module Searchable
    extend ActiveSupport::Concern

    # 가나가 들어간 검색어는 korean 사전이 가나를 버리므로 단어별 tsearch/LIKE AND로 처리한다.
    JAPANESE_KANA_REGEX = /[\p{Hiragana}\p{Katakana}･-ﾟ]/
    # 중복 제거 전 입력 토큰 수를 제한해 긴 입력의 파싱과 SQL 조건 수를 제한한다.
    SEARCH_MAX_TERMS = 10
    # websearch_to_tsquery는 공백뿐 아니라 괄호에 붙은 or도 연산자로 읽는다(`Ruby OR(performance)`).
    WEBSEARCH_SYNTAX = /"|(?:\A|[[:space:]])-|(?:\A|[[:space:]()])or(?:[[:space:]()]|\z)/i
    TECH_NAME = /\A(?:c(?:\+\+|#)?|java)\z/i
    # 영숫자·한글·가나 등 어휘소 문자나 LIKE 리터럴 기호가 하나 이상 있어야 유효 검색어로 본다.
    SEARCHABLE_TOKEN = /[[:alnum:]%_\\]/
    SHORT_ASCII_TOKEN = /\A[A-Za-z0-9]{1,2}\z/
    LIKE_LITERAL = /[%_\\]/
    KOREAN_REGEX = /[가-힣]/

    included do
      # 하이브리드 키워드 검색:
      #   1) tsvector_content_tsearch(textsearch_ko, 'korean') — 한국어 형태소 + 한자 + 영문 어휘소 + 별칭 그룹
      #   2) content / lower(content) LIKE(pg_bigm) — 가나 폴백, 사전에 없는 3자 이상 영문·2자 이상 한글 부분 일치,
      #      한국어 별칭 형태소 분절 보완
      #   3) taggings — 검색어 전체(단일 개념이면 별칭 포함)가 기사 태그와 일치하면 문서 없이도 후보 포함
      #
      # LIKE 분기는 content detoast + bigm recheck 비용이 크므로(개발 DB 3,746건 실측 140~285ms)
      # 사전에 등록된 별칭은 tsvector GIN을 우선 사용해 핵심어(ruby·rails·js·postgresql) 지연을 낮춘다.
      # ASCII 2자 이하 일반 단어(AI, Go, OS 등)와 비-가나 1자는 전문 검색만 쓴다.
      scope :full_text_search_for, ->(term, ranked_ids: []) do
        term = term.to_s.strip
        next none if term.blank?

        kana = term.match?(JAPANESE_KANA_REGEX)
        # 기존 가나 경로는 단어별 AND다. 그 외의 명시적 연산자(OR·제외·따옴표)는 websearch에만 맡긴다.
        explicit = !kana && term.match?(WEBSEARCH_SYNTAX)
        documents = PgSearch::Document.where(searchable_type: "Article")
        built = Articles::Searchable.keyword_query(term:, explicit:, documents:, connection:)
        next in_order_of(:id, ranked_ids) unless built

        matches, tsquery, tag_names = built
        sources = [ matches.select("searchable_id AS article_id", "ts_rank(tsvector_content_tsearch, #{tsquery}) AS score") ]
        sources << Articles::Searchable.tag_hits(tag_names) if tag_names
        if ranked_ids.any?
          sources << where(id: ranked_ids).reorder(nil).reselect("articles.id AS article_id, NULL::real AS score")
        end
        # 검색 문서·태그·벡터 후보의 UNION ALL을 기사당 한 행으로 집계한 뒤 페이지를 나눈다.
        hits = Article.unscoped.from("search_sources").group(:article_id).select("article_id, MAX(score) AS score")
        scope = with(search_sources: sources, search_hits: hits).joins(:search_hits)
        scope = scope.in_order_of(:id, ranked_ids, filter: false) if ranked_ids.any?
        scope.order("search_hits.score DESC", created_at: :desc, id: :desc)
      end
    end

    class << self
      # 일반 질의는 단어 수 상한·순수 기호 제외를 먼저 적용한 뒤 별칭 개념으로 묶는다.
      # 상한을 넘으면 nil을 반환해 호출부가 ranked_ids만 유지하도록 한다.
      #: (term: String, explicit: bool, documents: ActiveRecord::Relation, connection: untyped) -> [ActiveRecord::Relation, String, Array[String]?]?
      def keyword_query(term:, explicit:, documents:, connection:)
        if explicit
          tsquery = "websearch_to_tsquery('korean', #{connection.quote(term)})"
          return [ documents.where("tsvector_content_tsearch @@ websearch_to_tsquery('korean', ?)", term), tsquery, nil ]
        end

        words = term.split(/[[:space:]]+/, SEARCH_MAX_TERMS + 2).reject(&:empty?)
        return nil if words.size > SEARCH_MAX_TERMS

        # `&`, `/` 같은 순수 구두점 토큰은 별칭 인식·매칭 전에 제외해 빈 tsquery AND로 0건이 되지 않게 한다.
        effective_words = words.map { |word| Articles::SearchAliases.strip_punctuation(word) }
                               .select { |word| word.match?(SEARCHABLE_TOKEN) }
        concepts = Articles::SearchAliases.concepts(effective_words)
        # 불용어(on, to)는 별칭 인식 뒤에 뺀다. 먼저 빼면 Ruby on Rails가 Ruby·Rails 두 개념이 된다.
        singles = concepts.filter_map { |names| names.fetch(0) if names.one? && fts_only?(names.fetch(0)) }
        dropped = stopwords(singles)
        concepts = concepts.reject { |names| names.one? && dropped.include?(names.fetch(0)) }
        if concepts.empty?
          tsquery = "websearch_to_tsquery('korean', #{connection.quote(term)})"
          return [ documents.none, tsquery, [ term.downcase ] ]
        end

        matches = concepts.reduce(documents) { |scope, names| match_concept(scope, names) }
        tsquery = concept_tsquery(concepts, connection)
        tag_names = concepts.one? ? concepts.first : [ term.downcase ]
        [ matches, tsquery, tag_names ]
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
          return candidates.where("content ~* ?", "(^|[^a-z0-9_])#{Regexp.escape(word)}($|[^a-z0-9_+#])")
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
                                 .select("taggable_id AS article_id, 0::real AS score")
      end

      private

      # 별칭으로만 일치한 문서도 순위 점수를 받도록 개념별 OR tsquery를 AND(&&)로 결합한다.
      #: (Array[Array[String]] concepts, untyped connection) -> String
      def concept_tsquery(concepts, connection)
        parts = concepts.map do |names|
          query = names.one? ? names.fetch(0) : Articles::SearchAliases.websearch_or_query(Articles::SearchAliases.match_names(names))
          "websearch_to_tsquery('korean', #{connection.quote(query)})"
        end
        parts.one? ? parts.fetch(0) : "(#{parts.join(' && ')})"
      end
    end
  end
end
