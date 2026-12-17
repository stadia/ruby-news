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
      [ "rails", "레일즈", "ruby on rails", "ror" ],
      %w[postgresql postgres 포스트그레스],
      %w[javascript js 자바스크립트]
    ].map(&:freeze).freeze

    BY_WORDS = GROUPS.flat_map { |group| group.map { |name| [ name.split, group ] } }.to_h.freeze
    LENGTHS = BY_WORDS.keys.map(&:size).uniq.sort.reverse.freeze

    class << self
      # 긴 표기부터 소비한다. Ruby on Rails는 Ruby와 Rails 두 개념이 아니라 Rails 한 개념이다.
      #: (Array[String] words) -> Array[Array[String]]
      def concepts(words)
        tokens = words.map(&:downcase)
        groups = []
        until tokens.empty?
          length = LENGTHS.find { |n| n <= tokens.size && BY_WORDS.key?(tokens.first(n)) }
          key = tokens.shift(length || 1)
          groups << BY_WORDS.fetch(key, key)
        end
        groups.uniq
      end
    end
  end
end
