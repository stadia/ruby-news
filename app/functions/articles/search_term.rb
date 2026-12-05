# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  # 검색어 정규화. SPA 검색 셸(SpaController)과 검색 API가 같은 규칙을 쓴다.
  # 문자열이 아닌 값(`search[]=x` 같은 배열·해시)은 검색어가 아니다. SPA도 그런 키를 검색어로 읽지 않는다.
  module SearchTerm
    MAX_LENGTH = 100

    class << self
      #: (untyped raw) -> String?
      def normalize(raw)
        return unless raw.is_a?(String)

        raw.strip.first(MAX_LENGTH).presence
      end
    end
  end
end
