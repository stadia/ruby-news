# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  # 기사 요약 본문 마크다운 → sanitize한 HTML. 기사 상세 HTML(Show::Summary)과 상세 API가 같은 규칙을 쓴다.
  module BodyHtml
    class << self
      #: (String markdown) -> String
      def render(markdown)
        ActionController::Base.helpers.sanitize(Inkmark.to_html(markdown, options: { preset: :trusted }))
      end
    end
  end
end
