# frozen_string_literal: true

require "test_helper"

class LayoutFooterTest < ActionDispatch::IntegrationTest
  # 비로그인은 Rails 레이아웃을 쓰는 OAuth 결과 화면으로 본다(가입·로그인·소개는 SPA 셸). 이 화면이 SPA로 옮겨지면 다른 Rails 화면으로 다시 옮긴다(8단계 C·D).
  # 콜백은 install이 세션에 저장한 state만 받으므로, 공급자 authorize URL로 바로 보내면 연동이 항상 거부된다.
  test "Slack·Discord 연결 링크는 state를 발급하는 install 경로를 거친다" do
    get oauth_result_path(provider: "slack", success: "true")

    assert_select "footer a[href=?]", oauth_install_path(provider: "slack")
    assert_select "footer a[href=?]", oauth_install_path(provider: "discord")
    assert_select "footer a[href*='slack.com/oauth']", count: 0
    assert_select "footer a[href*='discord.com/oauth2']", count: 0
  end

  # 버튼 이름은 누르면 일어나는 일이어야 한다. 라이트 모드에서 보이는 버튼은 다크로 바꾼다.
  test "테마 전환 버튼의 접근 가능한 이름은 누르면 바뀔 테마를 말한다" do
    get oauth_result_path(provider: "slack", success: "true")

    assert_select "footer [data-action$='#setDarkTheme'] button[aria-label=?]", "다크 모드로 전환"
    assert_select "footer [data-action$='#setLightTheme'] button[aria-label=?]", "라이트 모드로 전환"
  end
end
