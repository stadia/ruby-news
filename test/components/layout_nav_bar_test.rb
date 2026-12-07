# frozen_string_literal: true

require "test_helper"

class LayoutNavBarTest < ActionDispatch::IntegrationTest
  # 로그아웃은 SPA 셸의 API 호출이 아니라 Rails 화면에서는 Turbo가 보내는 DELETE다.
  test "로그인한 내비게이션의 로그아웃은 DELETE로 /logout을 호출한다" do
    sign_in_as(users(:john))

    get oauth_result_path(provider: "slack", success: "true") # Rails 레이아웃이 남은 화면

    assert_select "a[href='/logout'][data-turbo-method='delete']"
  end
end
