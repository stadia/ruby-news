# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  # 한국어 질의 단어의 조사·어미 제거. 형태소 분석 결과와 말뭉치 빈도로 명사의 끝 글자를 지킨다.
  module KoreanEndings
    # 명사에 붙는 접미 동사(하다·되다). 홀로 나오면 뜻이 없다(하는).
    VERB_SUFFIXES = %w[하 한 할 해 했 하고 하여 해서 해야 합니다 되 된 될 돼 됐 되고 되어 돼서].freeze
    # 형태소 분석기가 단어 끝에 따로 떼어 놓는 조사·어미·접미 동사. 구문 검색이 이들까지 요구하지 않도록 질의에서 뗀다.
    KOREAN_ENDINGS = %w[
      은 는 이 가 을 를 의 에 에서 서의 에게 께 로 으로 와 과 랑 이랑 들 도 만 까지 부터 보다 처럼 마다 조차 이란 란 라는 이라는 라고 이라고 인데 세요
      었 았 였 다 ㄴ다 는다 입니다 습니다 인 인가 인가요
      게 기 지 고 며 면 으면 면서 으면서 려면 으려면 려고 으려고 도록 어 아 어서 아서 어야 아야 니 나 나요 을까 을까요 은가 는가 는지 은지 던 요
    ].concat(VERB_SUFFIXES).freeze
    # 혼자 남으면 명사의 끝 글자일 때가 많다(커버리지, 웨어). 다른 어미와 함께일 때만 뗀다(배포하지).
    AMBIGUOUS_ENDINGS = %w[지 어 아].freeze
    # 동사 어간에 바로 붙으면 질문의 술어다(줄이려면, 쓸 수 있을까). 주제어보다 드물어 IDF 자격을 차지한다.
    QUESTION_ENDINGS = %w[려면 으려면 을까 을까요 나요 는가 는지].freeze
    # 외래어 명사의 끝 글자이기도 한 조사(마이크로, 쇼피파이, 믹스인). 말뭉치에서 어간이 이 비율 이상 붙어 나오면 명사로 본다.
    # 운영 측정에서 명사는 0.8 이상, 조사는 0.6 미만이었다(#1419). 기사가 적으면 비율을 믿지 않고 조사로 본다.
    NOUN_FINALS = %w[로 이 인].freeze
    NOUN_FINAL_RATIO = 0.7
    NOUN_FINAL_MIN_ARTICLES = 10

    class << self
      # 한국어 단어 끝의 조사·어미를 뗀다(에이전트가 → 에이전트). 조사·어미만으로 된 단어(하는)는 버린다.
      # 형태소로 나뉘지 않는 단어(고, 회의)는 그대로 둔다. 질문의 술어(줄이려면)는 다른 단어가 있으면 버린다.
      #: (Array[String] words) -> Array[String]
      def strip(words)
        korean = words.grep(/\p{Hangul}/).uniq
        return words if korean.empty?

        predicates = []
        stems = Article.connection.select_rows(Article.sanitize_sql_array([
          "SELECT word, array_to_json(word::pdb.lindera('korean', 'stemmer=english')::text[]) FROM unnest(ARRAY[?]::text[]) AS word", korean
        ])).to_h do |word, json|
          tokens = JSON.parse(json)
          endings = endings_of(tokens)
          predicates << word if endings.size < tokens.size && QUESTION_ENDINGS.include?(endings.first)
          [ word, stem_of(word, endings) ]
        end
        [ words - predicates, words ].map { |kept| kept.map { |word| stems.fetch(word, word) }.reject(&:empty?) }.find(&:any?) || []
      end

      private

      #: (Array[String] tokens) -> Array[String]
      def endings_of(tokens)
        return [] if tokens.one?

        endings = tokens.reverse.take_while { |token| KOREAN_ENDINGS.include?(token) }.reverse
        return [] if endings.one? && AMBIGUOUS_ENDINGS.include?(endings.fetch(0))

        # 조사는 단어를 시작하지 못한다. 어미뿐이어도 맨 앞이 두 글자 이상의 조사 표기면 명사다(이란은).
        noun = endings.size == tokens.size && tokens.fetch(0).length > 1 && VERB_SUFFIXES.exclude?(tokens.fetch(0))
        noun ? endings.drop(1) : endings
      end

      #: (String word, Array[String] endings) -> String
      def stem_of(word, endings)
        stem = word.delete_suffix(endings.join)
        ending = endings.first.to_s
        NOUN_FINALS.include?(ending) && noun_final?(stem, ending) ? stem + ending : stem
      end

      #: (String stem, String ending) -> bool
      def noun_final?(stem, ending)
        return false if stem.empty?

        # COUNT를 두 번 하면 ParadeDB가 느린 집계 계획을 골라 한 조회로 센다.
        stems, nouns = [ stem, stem + ending ].map { |name| Articles::KeywordSearch.match(Article.kept, [ name ]).select(:id).to_sql }
        total, attached = Article.unscoped.from("(#{stems} OFFSET 0) AS stems")
                                 .joins("LEFT JOIN (#{nouns} OFFSET 0) AS nouns ON nouns.id = stems.id")
                                 .pick(Arel.sql("COUNT(*)"), Arel.sql("COUNT(nouns.id)"))
        return false if total.to_i < NOUN_FINAL_MIN_ARTICLES

        attached.to_i >= total.to_i * NOUN_FINAL_RATIO
      end
    end
  end
end
