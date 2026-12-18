# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  module Searchable
    extend ActiveSupport::Concern

    JAPANESE_KANA_REGEX = /[\p{Hiragana}\p{Katakana}･-ﾟ]/
    JAPANESE_SEARCH_MAX_TERMS = 10
    WEBSEARCH_SYNTAX = /"|(?:\A|[[:space:]])(?:-|or(?:[[:space:]]|\z))/i
    TECH_NAME = /\A(?:c(?:\+\+|#)?|java)\z/i

    included do
      scope :tiered_search_for, ->(term, semantic_ids: []) do
        words = term.split(/[[:space:]]+/).reject(&:empty?)
        next none if words.empty? || (term.match?(JAPANESE_KANA_REGEX) && words.size > JAPANESE_SEARCH_MAX_TERMS)

        concepts = Articles::SearchAliases.concepts(words)
        sources = Articles::Searchable.concept_sources(concepts, term)
        if semantic_ids.any?
          sources << where(id: semantic_ids).reorder(nil).reselect(
            "articles.id AS article_id, NULL::integer AS score, NULL::integer AS concept"
          )
        end
        # 같은 개념이 여러 문서와 태그에 나타나면 가장 높은 점수 한 건만 합산한다.
        best = Article.unscoped.from("search_sources").group(:article_id, :concept)
                      .select("article_id, concept, MAX(score) AS score")
        hits = Articles::Searchable.tier_hits(concepts.size)
        scope = with(search_sources: sources, concept_hits: best, search_hits: hits).joins(:search_hits)
                .order("search_hits.matched DESC", Arel.sql("CASE WHEN search_hits.matched > 0 THEN search_hits.score END DESC"))
        if semantic_ids.any?
          # 벡터 순위는 의미 전용 기사에만 적용한다. 키워드 동점도 임베딩 유무와 무관하다.
          vector_id = Arel.sql("CASE WHEN search_hits.matched = 0 THEN articles.id END")
          scope = scope.in_order_of(vector_id, semantic_ids, filter: false)
        end
        scope.order(Arel.sql("articles.published_at DESC NULLS LAST"), id: :desc)
      end

      # 명시적 연산자, 관리 화면과 AI 관련 기사 도구는 일부 일치로 확장하지 않는다.
      scope :full_text_search_for, ->(term) do
        term = term.to_s.strip
        next none if term.blank?

        words = term.split(/[[:space:]]+/).reject(&:empty?)
        kana = term.match?(JAPANESE_KANA_REGEX)
        next none if kana && words.size > JAPANESE_SEARCH_MAX_TERMS

        # 명시적 websearch 문법은 원문 그대로 넘긴다. 일반 검색은 순위 계산에도 개념당 대표 표기 하나만 쓴다.
        explicit = !kana && term.match?(WEBSEARCH_SYNTAX)
        concepts = Articles::SearchAliases.concepts(words) unless explicit
        rank_term = concepts ? concepts.map(&:first).join(" ") : term
        tsquery = "websearch_to_tsquery('korean', #{connection.quote(rank_term)})"
        documents = PgSearch::Document.where(searchable_type: "Article")
        if concepts
          matches = concepts.reduce(documents) { |scope, names| Articles::Searchable.match_concept(scope, names) }
          tag_names = concepts.one? ? concepts.first : [ term.downcase ]
        else
          matches = documents.where("tsvector_content_tsearch @@ #{tsquery}")
        end

        sources = [ matches.select("searchable_id AS article_id", "ts_rank(tsvector_content_tsearch, #{tsquery}) AS score") ]
        sources << Articles::Searchable.tag_hits(tag_names).select("0::real AS score") if tag_names
        # 여러 문서와 태그가 겹쳐도 기사당 한 행으로 집계한다.
        hits = Article.unscoped.from("search_sources").group(:article_id).select("article_id, MAX(score) AS score")
        with(search_sources: sources, search_hits: hits).joins(:search_hits)
          .order("search_hits.score DESC", created_at: :desc, id: :desc)
      end
    end

    class << self
      # 개념 번호는 1부터, 0은 질의 전체와 일치한 태그, NULL은 벡터 후보를 뜻한다.
      #: (Array[Array[String]] concepts, String term) -> Array[ActiveRecord::Relation]
      def concept_sources(concepts, term)
        documents = PgSearch::Document.where(searchable_type: "Article")
                                     .joins("INNER JOIN articles ON articles.id = pg_search_documents.searchable_id")
        tag_score = "#{Articles::SearchRanking::TAG_SCORE} AS score"
        sources = concepts.each_with_index.flat_map do |names, index|
          number = "#{index + 1} AS concept"
          [ match_concept(documents, names).select("searchable_id AS article_id", field_score(names, term), number),
            tag_hits(names).select(tag_score, number) ]
        end
        sources << tag_hits([ term.downcase ]).select(tag_score, "0 AS concept") if concepts.size > 1
        sources
      end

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

      #: (Array[String] names, String term) -> Arel::Nodes::BoundSqlLiteral
      def field_score(names, term)
        word = names.fetch(0)
        if names.size > 1
          pattern = names.map { |name| alias_pattern(name) }.join("|")
        elsif word.match?(TECH_NAME)
          pattern = tech_pattern(word)
        else
          pattern = Regexp.escape(word)
          stem = word unless word.match?(/[%_\\]/)
        end
        # 개별 개념뿐 아니라 검색어 전체와 같은 제목도 정확 일치다.
        Articles::SearchRanking.document_score(names | [ term.downcase ], pattern, stem)
      end

      #: (String name) -> String
      def alias_pattern(name)
        literal = name.split.map { |part| Regexp.escape(part) }.join("[[:space:]]+")
        # Node.js나 확장자 .js를 JS 약어로 중복 인식하지 않는다.
        left = name == "js" ? "(?<!node[[:space:]]+)(?<![a-z0-9_.])" : "(?<![a-z0-9_])"
        "#{left}#{literal}(?![a-z0-9_])"
      end

      #: (String word) -> String
      def tech_pattern(word)
        "(^|[^a-z0-9_])#{Regexp.escape(word)}($|[^a-z0-9_+#])"
      end

      #: (ActiveRecord::Relation documents, Array[String] names) -> ActiveRecord::Relation
      def match_concept(documents, names)
        return match_word(documents, names.fetch(0)) if names.one?

        # 별칭은 bigm으로 먼저 좁힌 후 실제 기술명의 경계와 연속된 단어 순서를 확인한다.
        names.map do |name|
          pattern = name.split.map { |part| Article.sanitize_sql_like(part) }.join("%")
          documents.where("lower(content) LIKE ? AND content ~* ?", "%#{pattern}%", alias_pattern(name))
        end.reduce(&:or)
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
        return partial if word.match?(/[%_\\]/)
        return fts if word.length == 1 && !word.match?(JAPANESE_KANA_REGEX)

        fts.or(partial)
      end

      #: (Array[String] names) -> ActiveRecord::Relation
      def tag_hits(names)
        # 검색 문서의 재색인 없이 태그명 변경과 연결 해제를 반영한다.
        tags = Tag.where("lower(name) IN (?)", names)
        ActsAsTaggableOn::Tagging.where(taggable_type: "Article", context: "tags", tag_id: tags.select(:id))
                                 .select("taggable_id AS article_id")
      end
    end
  end
end
