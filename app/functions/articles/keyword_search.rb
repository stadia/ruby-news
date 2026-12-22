# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  # ParadeDB(BM25) 기사 키워드 검색. 인덱스는 articles_search_idx 하나이고 필드마다 세 토크나이저를 둔다:
  # 기본(한국어 형태소 + 영어 어간), *_code(버전·기술명), *_gram(일본어 부분 일치용 2-gram).
  module KeywordSearch
    WEIGHTS = { title: 5, title_ko: 5, title_ja: 5, search_key_text: 3, search_detail_text: 2, body: 1 }.freeze
    VERSION = /\A[0-9]+(?:\.[0-9]+)*\z/
    # 형태소·어간 분석이 망가뜨리는 이름(C, C++, claude_code, node.js). 인덱스의 *_code 토큰과 맞는다.
    CODE_NAME = /\A(?:c|java|(?=.*[+#_.])[A-Za-z0-9_.+#]+)\z/i
    CJK = /[\p{Hiragana}\p{Katakana}\p{Han}]/
    KOREAN_STOPWORDS = %w[그리고 또는 및 에서].freeze

    class << self
      # 이름(별칭) 중 하나라도 어느 필드에든 나오는 기사. 필드 가중치는 pdb.score에 반영된다.
      #: (ActiveRecord::Relation articles, Array[String] names) -> ActiveRecord::Relation
      def match(articles, names)
        hits = Articles::SearchAliases.match_names(names).flat_map do |name|
          WEIGHTS.map { |field, weight| match_field(field, name, weight) }
        end
        articles.merge(hits.reduce(:or))
      end

      # AND 조건에 넣으면 결과를 0건으로 만드는 흔한 단어.
      #: (Array[String] words) -> Array[String]
      def stopwords(words)
        return [] if words.empty?

        english = Article.connection.select_values(Article.sanitize_sql_array([
          "SELECT word FROM unnest(ARRAY[?]::text[]) AS word WHERE numnode(websearch_to_tsquery('english', word)) = 0", words
        ]))
        words & (KOREAN_STOPWORDS | english)
      end

      private

      #: (Symbol field, String name, Integer weight) -> ActiveRecord::Relation
      def match_field(field, name, weight)
        articles = Article.unscoped
        code = -> { articles.search(field, field_alias: "#{field}_code") }
        # 4.0은 4.0.10과 맞고 3.4.0·4.05와는 맞지 않는다.
        return code.call.regex("#{Regexp.escape(name)}(\\.[0-9]+)*", boost: weight) if name.match?(VERSION)
        # "Node JS" 안의 js는 Node.js를 가리킨다.
        return code.call.near(ParadeDB.boost(ParadeDB.prox_not("js", "node", pre_distance: 1), weight)) if name == "js"

        text = ParadeDB.boost(name, weight)
        return code.call.phrase(text) if name.match?(CODE_NAME)
        return articles.search(field, field_alias: "#{field}_gram").phrase(text) if name.length > 1 && name.match?(CJK)

        articles.search(field).phrase(text)
      end
    end
  end
end
