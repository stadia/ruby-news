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
      scope :full_text_search_for, ->(term, ranked_ids: []) do
        term = term.to_s.strip
        next none if term.blank?

        words = term.split(/[[:space:]]+/).reject(&:empty?)
        kana = term.match?(JAPANESE_KANA_REGEX)
        next in_order_of(:id, ranked_ids) if kana && words.size > JAPANESE_SEARCH_MAX_TERMS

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
      #: (ActiveRecord::Relation documents, Array[String] names) -> ActiveRecord::Relation
      def match_concept(documents, names)
        return match_word(documents, names.fetch(0)) if names.one?

        # 별칭은 bigm으로 먼저 좁힌 후 실제 기술명의 경계와 연속된 단어 순서를 확인한다.
        names.map do |name|
          parts = name.split
          pattern = parts.map { |part| Article.sanitize_sql_like(part) }.join("%")
          literal = parts.map { |part| Regexp.escape(part) }.join("[[:space:]]+")
          # Node.js나 확장자 .js를 JS 약어로 중복 인식하지 않는다.
          left = name == "js" ? "(?<!node[[:space:]]+)(?<![a-z0-9_.])" : "(?<![a-z0-9_])"
          documents.where("lower(content) LIKE ? AND content ~* ?", "%#{pattern}%", "#{left}#{literal}(?![a-z0-9_])")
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
          return candidates.where("content ~* ?", "(^|[^a-z0-9_])#{Regexp.escape(word)}($|[^a-z0-9_+#])")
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
                                 .select("taggable_id AS article_id, 0::real AS score")
      end
    end
  end
end
