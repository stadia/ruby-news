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
    # 조사·어미 표기와 같지만 명사로도 쓰이는 첫 토큰(이란은 → 이란).
    NOUN_LIKE_ENDINGS = %w[이란].freeze
    # 동사 어간에 바로 붙으면 질문의 술어다(줄이려면, 쓸 수 있을까). 주제어보다 드물어 IDF 자격을 차지한다.
    # 나요는 "죽나요"처럼 핵심 동사에 붙어 주제어를 지울 수 있어 제외한다.
    QUESTION_ENDINGS = %w[려면 으려면 을까 을까요 는가 는지].freeze
    # 외래어 명사의 끝 글자이기도 한 조사(마이크로, 쇼피파이, 믹스인). 말뭉치에서 어간이 이 비율 이상 붙어 나오면 명사로 본다.
    # 운영 측정에서 명사는 0.80 이상, 적용 대상 조사(로·이·인)는 최대 0.24였다(#1419). 기사가 적으면 비율을 믿지 않고 조사로 본다.
    NOUN_FINALS = %w[로 이 인].freeze
    NOUN_FINAL_RATIO = 0.7
    NOUN_FINAL_MIN_ARTICLES = 10

    class << self
      # 한국어 단어 끝의 조사·어미를 형태소 분석으로 뗀다(에이전트가 → 에이전트).
      # 조사·어미만으로 된 단어(하는, 까지는)는 버리되 명사와 표기가 겹치는 첫 토큰(이란은 → 이란)은 남긴다.
      # 형태소로 나뉘지 않는 단어(고, 회의)는 그대로 두고, drop_predicates가 참이면
      # 어미 앞 토큰이 하나인 질문의 술어(줄이려면)를 다른 단어가 있을 때 버린다.
      # 로·이·인으로 끝나고 한글 어간이 남으면 말뭉치 집계 조회로 명사 끝 글자 여부를 판별한다.
      #: (Array[String] words, ?drop_predicates: bool) -> Array[String]
      def strip(words, drop_predicates: true)
        korean = words.grep(/\p{Hangul}/).uniq
        return words if korean.empty?

        predicates = []
        stems = Article.connection.select_rows(Article.sanitize_sql_array([
          "SELECT word, array_to_json(word::pdb.lindera('korean', 'stemmer=english')::text[]) FROM unnest(ARRAY[?]::text[]) AS word", korean
        ])).to_h do |word, json|
          tokens = JSON.parse(json)
          endings = endings_of(tokens)
          predicates << word if drop_predicates && tokens.size - endings.size == 1 && QUESTION_ENDINGS.include?(endings.first)
          [ word, stem_of(word, endings) ]
        end
        [ words - predicates, words ].map { |kept| kept.map { |word| stems.fetch(word, word) }.reject(&:empty?) }.find(&:any?) || []
      end

      private

      #: (Array[String] tokens) -> Array[String]
      def endings_of(tokens)
        return [] unless tokens.many?

        endings = tokens.reverse.take_while { |token| KOREAN_ENDINGS.include?(token) }.reverse
        return [] if endings.one? && AMBIGUOUS_ENDINGS.include?(endings.fetch(0))

        # 조사는 단어를 시작하지 못한다. 어미뿐이어도 명사와 표기가 겹치는 첫 토큰이면 명사로 남긴다(이란은 → 이란).
        endings.size == tokens.size && NOUN_LIKE_ENDINGS.include?(tokens.fetch(0)) ? endings.drop(1) : endings
      end

      #: (String word, Array[String] endings) -> String
      def stem_of(word, endings)
        stem = word.delete_suffix(endings.join)
        ending = endings.first.to_s
        NOUN_FINALS.include?(ending) && noun_final?(stem, ending) ? stem + ending : stem
      end

      #: (String stem, String ending) -> bool
      def noun_final?(stem, ending)
        # 어간이 한글로 끝나지 않거나(AI로, Rails이) 이미 아는 별칭(루비로, 레일즈로)이면 조사다.
        return false if stem.empty? || !stem.match?(/\p{Hangul}\z/) || Articles::SearchAliases::BY_WORDS.key?([ stem.downcase ])

        # COUNT를 두 번 하면 ParadeDB가 느린 집계 계획을 골라 OFFSET 0 장벽을 둔 한 조회로 센다.
        stems_rel, nouns_rel = [ stem, stem + ending ].map do |name|
          Articles::KeywordSearch.match(Article.kept, [ name ]).select(:id).offset(0)
        end
        stems_table = Arel::Table.new(:stems)
        nouns_table = Arel::Table.new(:nouns)
        nouns_join = stems_table.join(nouns_rel.arel.as("nouns"), Arel::Nodes::OuterJoin)
                                .on(nouns_table[:id].eq(stems_table[:id]))
                                .join_sources
        total, attached = Article.unscoped.from(stems_rel, :stems)
                                 .joins(nouns_join)
                                 .pick(Arel.sql("COUNT(*)"), Arel.sql("COUNT(nouns.id)"))
        return false if total.to_i < NOUN_FINAL_MIN_ARTICLES

        attached.to_i >= total.to_i * NOUN_FINAL_RATIO
      end
    end
  end
end
