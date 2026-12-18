# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# Article의 키워드·단계별 검색 스코프. 검색 문서(pg_search_documents)는 Article의 multisearchable이 만든다.
module Articles
  module Searchable
    extend ActiveSupport::Concern

    JAPANESE_KANA_REGEX = Articles::SearchMatcher::JAPANESE_KANA_REGEX
    # 중복 제거 전 입력 토큰 수를 제한해 긴 입력의 파싱과 SQL 조건 수를 제한한다.
    SEARCH_MAX_TERMS = 10
    # websearch_to_tsquery는 공백뿐 아니라 괄호에 붙은 or도 연산자로 읽는다(`Ruby OR(performance)`).
    WEBSEARCH_SYNTAX = /"|(?:\A|[[:space:]])-|(?:\A|[[:space:]()])or(?:[[:space:]()]|\z)/i
    # 영숫자·한글·가나 등 어휘소 문자나 LIKE 리터럴 기호가 하나 이상 있어야 유효 검색어로 본다.
    SEARCHABLE_TOKEN = /[[:alnum:]%_\\]/

    included do
      # 기사 검색 API와 SPA ItemList의 단계별 검색: 전체 일치 → IDF 기반 일부 일치 → 의미 전용.
      # 10단어를 초과한 일반 질의는 키워드 검색을 생략하고 semantic_ids(의미 전용)만 유지한다.
      # vector_ids: HNSW 최근접 순위. 단계·IDF·등급·점수가 같은 키워드 기사의 동점을 발행일보다 먼저 푼다.
      scope :tiered_search_for, ->(term, semantic_ids: [], vector_ids: []) do
        term = term.to_s.strip
        next none if term.blank?

        normalized = Articles::Searchable.normalize_concepts(term)
        next in_order_of(:id, semantic_ids) unless normalized

        concepts, normalized_term = normalized
        # 호출자 스코프(예: kept.confirmed)의 WHERE 조건을 CTE 안으로 내려 미확인·삭제 기사를 제외한다.
        article_filter = except(:order, :limit, :offset, :select, :distinct, :group, :having)
        sources = Articles::SearchMatcher.concept_sources(concepts, normalized_term, articles: article_filter)
        if semantic_ids.any?
          sources << where(id: semantic_ids).reorder(nil).reselect(
            "articles.id AS article_id, NULL::integer AS base_score, NULL::integer AS concept, " \
            "FALSE AS tagged, FALSE AS titled, FALSE AS documented"
          )
        end
        # 같은 개념이 여러 문서와 태그에 나타나도 한 번만 집계한다. 필드 점수는 자격 판정 뒤에 계산한다.
        best = Article.unscoped.from("search_sources").group(:article_id, :concept)
                      .select("article_id, concept, MAX(base_score) AS base_score, BOOL_OR(tagged) AS tagged, " \
                              "BOOL_OR(titled) AS titled, BOOL_OR(documented) AS documented")
        # 개념이 0개(순수 기호·불용어만 입력)여도 질의 전체 태그(concept=0)와 의미 전용(matched=0)은 유지한다.
        numeric = concepts.each_with_index.filter_map { |names, index| index + 1 if names.fetch(0).match?(Articles::SearchRanking::VERSION) }
        qualified = Articles::SearchMatcher.tier_hits([ concepts.size, 1 ].max, numeric:)
        idf = Articles::SearchMatcher.concept_idf(article_filter)
        hits = Articles::SearchRanking.ranked_hits(concepts, normalized_term)
        # 단계 → 일부 일치는 일치 IDF 합 → 등급 → 필드 점수. 전체 일치는 IDF 합이 모두 같아 등급부터 비교한다.
        scope = with(search_sources: sources, concept_hits: best, concept_idf: idf, qualified_hits: qualified, search_hits: hits).joins(:search_hits)
                .order("search_hits.tier DESC",
                       Arel.sql("CASE WHEN search_hits.tier = 1 THEN search_hits.idf END DESC NULLS LAST"),
                       Arel.sql("CASE WHEN search_hits.tier > 0 THEN search_hits.grade END DESC NULLS LAST"),
                       Arel.sql("CASE WHEN search_hits.tier > 0 THEN search_hits.score END DESC NULLS LAST"))
        if semantic_ids.any?
          # 의미 전용 기사는 임계값 안 벡터 후보 순서(거리순)를 따른다.
          vector_id = Arel.sql("CASE WHEN search_hits.tier = 0 THEN articles.id END")
          scope = scope.in_order_of(vector_id, semantic_ids, filter: false)
        end
        if vector_ids.any?
          # 키워드 기사의 동점은 최근접 순위가 먼저, 순위 밖 기사는 그 뒤(발행일순)다. 임베딩 장애면 생략된다.
          keyword_id = Arel.sql("CASE WHEN search_hits.tier > 0 THEN articles.id END")
          scope = scope.in_order_of(keyword_id, vector_ids, filter: false)
        end
        scope.order(Arel.sql("articles.published_at DESC NULLS LAST"), id: :desc)
      end

      # 명시적 연산자, 관리 화면, AI 관련 기사 도구는 일부 일치로 완화하지 않는 엄격한 AND 검색을 쓴다.
      #   1) tsvector_content_tsearch(textsearch_ko, 'korean') — 한국어 형태소 + 한자 + 영문 어휘소 + 별칭 그룹
      #   2) lower(content) LIKE(pg_bigm) — 가나·한자 등 폴백, 기술명 경계 검사, LIKE 리터럴 검색
      #   3) taggings — 검색어 전체(단일 개념이면 별칭 포함)가 기사 태그와 일치하면 문서 없이도 후보 포함
      scope :full_text_search_for, ->(term) do
        term = term.to_s.strip
        next none if term.blank?

        documents = PgSearch::Document.where(searchable_type: "Article")
        if Articles::Searchable.explicit_syntax?(term)
          matches, tsquery = Articles::SearchMatcher.explicit_query(term:, documents:, connection:)
          tag_names = nil
        else
          normalized = Articles::Searchable.normalize_concepts(term)
          next none unless normalized

          concepts, normalized_term = normalized
          matches, tsquery, tag_names = Articles::SearchMatcher.and_query(
            concepts:, normalized_term:, term:, documents:, connection:
          )
        end

        sources = [ matches.select("searchable_id AS article_id", "ts_rank(tsvector_content_tsearch, #{tsquery}) AS score") ]
        sources << Articles::SearchMatcher.tag_hits(tag_names).select("0::real AS score") if tag_names
        # 여러 문서와 태그가 겹쳐도 기사당 한 행으로 집계한다.
        hits = Article.unscoped.from("search_sources").group(:article_id).select("article_id, MAX(score) AS score")
        with(search_sources: sources, search_hits: hits).joins(:search_hits)
          .order("search_hits.score DESC", created_at: :desc, id: :desc)
      end
    end

    class << self
      # 가나가 없는 질의에서만 OR·제외·따옴표를 명시적 websearch 문법으로 해석한다.
      #: (untyped term) -> bool
      def explicit_syntax?(term)
        value = term.to_s.strip
        return false if value.blank?

        !JAPANESE_KANA_REGEX.match?(value) && WEBSEARCH_SYNTAX.match?(value)
      end

      # 일반 질의는 단어 수 상한·구두점 제거·별칭 인식·불용어 제외를 거쳐 개념 목록과 정규화 문자열을 반환한다.
      # 중복 제거 전 SEARCH_MAX_TERMS를 초과하면 nil을 반환해 키워드 검색을 생략한다.
      #: (String term) -> [Array[Array[String]], String]?
      def normalize_concepts(term)
        words = term.split(/[[:space:]]+/, SEARCH_MAX_TERMS + 2).reject(&:empty?)
        return nil if words.size > SEARCH_MAX_TERMS

        normalized_term = words.join(" ").downcase
        # `&`, `/` 같은 순수 구두점 토큰은 별칭 인식·매칭 전에 제외해 빈 tsquery나 개념 수 부풀림을 막는다.
        effective_words = words.map { |word| Articles::SearchAliases.strip_punctuation(word) }
                               .select { |word| word.match?(SEARCHABLE_TOKEN) }
        concepts = Articles::SearchAliases.concepts(effective_words)
        # 불용어(on, to)는 별칭 인식 뒤에 뺀다. 먼저 빼면 Ruby on Rails가 Ruby·Rails 두 개념이 된다.
        singles = concepts.filter_map { |names| names.fetch(0) if names.one? && Articles::SearchMatcher.fts_only?(names.fetch(0)) }
        dropped = Articles::SearchMatcher.stopwords(singles)
        concepts = concepts.reject { |names| names.one? && dropped.include?(names.fetch(0)) }
        [ concepts, normalized_term ]
      end
    end
  end
end
