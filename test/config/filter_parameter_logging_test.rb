# frozen_string_literal: true

require "test_helper"

# Discord·Slack webhook URL에는 토큰이 들어 있어 로그에서 가린다(#1320).
class FilterParameterLoggingTest < ActiveSupport::TestCase
  test "webhook_url 파라미터를 가린다" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    url = "https://discord.com/api/webhooks/1/secret-token"

    filtered = filter.filter("webhook_url" => url, "channel" => { "webhook_url" => url })

    assert_equal "[FILTERED]", filtered["webhook_url"]
    assert_equal "[FILTERED]", filtered["channel"]["webhook_url"]
  end
end
