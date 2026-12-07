# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# Slack·Discord 연동 결과 셸(/:provider/result)의 페이지 제목. 서버 상태가 없어 성공 여부는 쿼리로만 정한다.
module OauthResult
  class << self
    #: (provider: String, success: bool) -> String
    def page_title(provider:, success:)
      name = provider.capitalize
      title = success ? I18n.t("oauth.result.success_title", provider: name) : I18n.t("oauth.result.failure_title", provider: name)
      I18n.t("oauth.result.page_title", title:)
    end
  end
end
