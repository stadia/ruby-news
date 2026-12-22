# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  module SearchAliases
    GROUPS = [
      [ "solid cable", "solidcable" ],
      [ "active record", "activerecord" ],
      [ "node.js", "nodejs", "node js" ],
      %w[ruby 루비],
      [ "rails", "레일즈", "레일스", "ruby on rails", "ror" ],
      %w[postgresql postgres 포스트그레스],
      %w[javascript js 자바스크립트]
    ].map(&:freeze).freeze

    # 문서 매칭에서는 다른 표기(rails)에 완전히 포함되는 중복 다단어 표기를 제외한다(질의 인식·태그 조회에는 유지).
    REDUNDANT_MATCH_NAMES = [ "ruby on rails" ].freeze

    # 내부 기호(node.js)와 끝의 기술명 기호(C++, C#)를 보존하고 앞뒤에 붙은 나머지 기호를 벗긴다.
    # 형태소 분석기가 기호도 토큰으로 남겨, 벗기지 않으면 "ruby*"가 기호까지 있는 글만 찾는다.
    EDGE_PUNCTUATION = /\A[^[:alnum:]_]+|[^[:alnum:]\p{M}_+#]+\z/

    BY_WORDS = GROUPS.flat_map { |group| group.map { |name| [ name.split, group ] } }.to_h.freeze
    LENGTHS = BY_WORDS.keys.map(&:size).uniq.sort.reverse.freeze

    class << self
      #: (String word) -> String
      def strip_punctuation(word)
        word.gsub(EDGE_PUNCTUATION, "")
      end

      # 긴 표기부터 소비한다. Ruby on Rails는 Ruby와 Rails 두 개념이 아니라 Rails 한 개념이다.
      #: (Array[String] words) -> Array[Array[String]]
      def concepts(words)
        tokens = words.map { |word| strip_punctuation(word).downcase }.reject(&:empty?)
        groups = []
        until tokens.empty?
          length = LENGTHS.find { |n| n <= tokens.size && BY_WORDS.key?(tokens.first(n)) }
          key = tokens.shift(length || 1)
          groups << BY_WORDS.fetch(key, key)
        end
        groups.uniq
      end

      #: (Array[String] names) -> Array[String]
      def match_names(names)
        names - REDUNDANT_MATCH_NAMES
      end
    end
  end
end
