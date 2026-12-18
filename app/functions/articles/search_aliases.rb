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

    # tsvector 토큰만으로 인접 문맥("Node JS" 안의 "js")을 가를 수 없는 약어의 경계 정규식.
    BOUNDARY_PATTERNS = {
      "js" => "(?<!node[[:space:]]+)(?<![a-z0-9_.])js(?![a-z0-9_])"
    }.freeze

    # 기술명 기호(+, #, -, %, _, \)와 내부 점(node.js)을 보존하고 앞뒤 문장 구두점만 벗긴다.
    EDGE_PUNCTUATION = /\A[()\[\]{},;:!?.]+|[()\[\]{},;:!?.]+\z/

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

      #: (String name) -> String?
      def boundary_pattern(name)
        BOUNDARY_PATTERNS[name]
      end

      #: (Array[String] names) -> String
      def websearch_or_query(names)
        names.map { |name| name.include?(" ") ? %("#{name}") : name }.join(" OR ")
      end
    end
  end
end
