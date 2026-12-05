# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  # 검색어 정규화. SPA 검색 셸(SpaMeta)과 검색 API가 같은 규칙을 쓴다.
  module SearchTerm
    MAX_LENGTH = 100

    class << self
      #: (untyped raw) -> String?
      def normalize(raw)
        raw.to_s.strip.first(MAX_LENGTH).presence
      end
    end
  end
end
