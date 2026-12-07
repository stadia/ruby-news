# frozen_string_literal: true

require "application_system_test_case"

class DesignThemeTest < ApplicationSystemTestCase
  # 가입 화면이 SPA 셸이 되어 Rails 폼 카드는 계정 편집 화면(로그인 필요)에 있다. 8단계 D에서 계정 편집도 옮겨지면 다시 옮긴다.
  test "회원 카드의 모서리는 24px를 유지한다" do
    login_as users(:john), scope: :user
    visit edit_user_registration_path

    card = find("form .rounded-2xl", match: :first)

    assert_equal "24px", card.evaluate_script("getComputedStyle(this).borderTopLeftRadius")
  end

  # OAuth 결과 화면도 이후 PR(8단계 PR 4)에서 SPA로 옮겨지므로, 그때 이 테마 테스트들의 Rails 화면도 다시 바꿔야 한다.
  test "테마 선택은 주소창 색을 바꾸고 선택을 지우면 OS media로 복원한다" do
    visit oauth_result_path(provider: "slack", success: "true")
    page.execute_script("localStorage.theme = 'light'")
    page.refresh

    find('footer button[aria-label="다크 모드로 전환"]').click

    assert_equal [ [ "light", "not all" ], [ "dark", "all" ] ], theme_media
    find('footer button[aria-label="라이트 모드로 전환"]').click

    assert_equal [ [ "light", "all" ], [ "dark", "not all" ] ], theme_media

    page.execute_script(<<~JS)
      localStorage.removeItem('theme');
      const element = document.querySelector('[data-controller~="ruby-ui--theme-toggle"]');
      window.Stimulus.getControllerForElementAndIdentifier(element, 'ruby-ui--theme-toggle').setTheme();
    JS

    assert_equal [ [ "light", "(prefers-color-scheme: light)" ], [ "dark", "(prefers-color-scheme: dark)" ] ], theme_media
  end

  test "모듈 로드 없이도 첫 화면의 주소창 색은 저장된 테마를 따른다" do
    visit oauth_result_path(provider: "slack", success: "true")
    page.execute_script("localStorage.theme = 'light'")
    browser = page.driver.browser
    browser.execute_cdp("Emulation.setEmulatedMedia", features: [ { name: "prefers-color-scheme", value: "dark" } ])
    browser.execute_cdp("Network.enable")
    browser.execute_cdp("Network.setBlockedURLs", urls: [ "*.js*", "*googletagmanager*" ])
    page.refresh

    assert_equal "undefined", page.evaluate_script("typeof window.Stimulus")
    assert_selector "html.theme-light"
    assert_equal [ [ "light", "all" ], [ "dark", "not all" ] ], theme_media
  ensure
    browser&.execute_cdp("Network.setBlockedURLs", urls: [])
    browser&.execute_cdp("Emulation.setEmulatedMedia", features: [])
  end

  test "저장소 읽기가 차단돼도 초기 스크립트와 컨트롤러는 OS 테마를 적용한다" do
    visit oauth_result_path(provider: "slack", success: "true")
    browser = page.driver.browser
    script = browser.execute_cdp("Page.addScriptToEvaluateOnNewDocument", source: <<~JS)
      Object.defineProperty(window, 'localStorage', {
        get() { throw new DOMException('Blocked', 'SecurityError'); }
      });
    JS
    browser.execute_cdp("Emulation.setEmulatedMedia", features: [ { name: "prefers-color-scheme", value: "dark" } ])
    browser.execute_cdp("Network.enable")

    [ true, false ].each do |block_modules|
      browser.execute_cdp("Network.setBlockedURLs", urls: block_modules ? [ "*.js*", "*googletagmanager*" ] : [])
      page.refresh
      unless block_modules
        page.execute_script(<<~JS)
          const element = document.querySelector('[data-controller~="ruby-ui--theme-toggle"]');
          window.Stimulus.getControllerForElementAndIdentifier(element, 'ruby-ui--theme-toggle').setTheme();
        JS
      end

      assert_selector "html.dark.theme-dark"
      assert_no_selector "html.light, html.theme-light"
      assert_equal [ [ "light", "(prefers-color-scheme: light)" ], [ "dark", "(prefers-color-scheme: dark)" ] ], theme_media
      assert_equal "undefined", page.evaluate_script("typeof window.Stimulus") if block_modules
    end
  ensure
    browser&.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: script["identifier"]) if script
    browser&.execute_cdp("Network.setBlockedURLs", urls: [])
    browser&.execute_cdp("Emulation.setEmulatedMedia", features: [])
  end

  test "저장소 쓰기가 차단돼도 선택한 테마와 주소창 색을 적용한다" do
    visit oauth_result_path(provider: "slack", success: "true")
    page.execute_script(<<~JS)
      localStorage.theme = 'light';
      const storage = localStorage;
      Object.defineProperty(window, 'localStorage', {
        value: {
          get theme() { return storage.theme; },
          set theme(value) { throw new DOMException('Blocked', 'SecurityError'); }
        }
      });
      const element = document.querySelector('[data-controller~="ruby-ui--theme-toggle"]');
      window.Stimulus.getControllerForElementAndIdentifier(element, 'ruby-ui--theme-toggle').setTheme();
    JS

    find('footer button[aria-label="다크 모드로 전환"]').click

    assert_selector "html.dark.theme-dark"
    assert_no_selector "html.light, html.theme-light"
    assert_equal [ [ "light", "not all" ], [ "dark", "all" ] ], theme_media
    assert_equal "light", page.evaluate_script("localStorage.theme"), "다크를 선택해도 쓰기 실패로 저장값은 바뀌지 않는다"

    find('footer button[aria-label="라이트 모드로 전환"]').click

    assert_selector "html.light.theme-light"
    assert_no_selector "html.dark, html.theme-dark"
    assert_equal [ [ "light", "all" ], [ "dark", "not all" ] ], theme_media
  end

  test "저장소 접근이 차단돼도 Turbo 이동 후 선택한 테마를 유지한다" do
    browser = nil
    [ true, false ].each do |block_read|
      visit oauth_result_path(provider: "slack", success: "true")
      browser = page.driver.browser
      browser.execute_cdp("Emulation.setEmulatedMedia", features: [ { name: "prefers-color-scheme", value: "light" } ])
      page.execute_script("localStorage.theme = 'light'")
      page.refresh
      page.execute_script(<<~JS)
        const storage = localStorage;
        Object.defineProperty(window, 'localStorage', {
          get() {
            if (#{block_read}) throw new DOMException('Blocked', 'SecurityError');
            return {
              get theme() { return storage.theme; },
              set theme(value) { throw new DOMException('Blocked', 'SecurityError'); }
            };
          }
        });
        window.themeNavigationMarker = 'same-document';
      JS

      find('footer button[aria-label="다크 모드로 전환"]').click

      assert_selector "html.dark.theme-dark"

      # 로그인·가입·비밀번호 찾기·개인정보처리방침은 SPA 셸이 됐고 OAuth 결과 화면에는 다른 Rails 화면으로 가는 링크가 없어, Rails 화면끼리의 Turbo 이동은 Turbo.visit으로 연다.
      page.execute_script("Turbo.visit('#{oauth_result_path(provider: "discord", success: "true")}')")

      assert_current_path oauth_result_path(provider: "discord", success: "true")
      assert_equal "same-document", page.evaluate_script("window.themeNavigationMarker")
      assert_selector "html.dark.theme-dark"
      assert_no_selector "html.light, html.theme-light"
      assert_equal [ [ "light", "not all" ], [ "dark", "all" ] ], theme_media
    end
  ensure
    browser&.execute_cdp("Emulation.setEmulatedMedia", features: [])
  end

  private

  def theme_media
    page.evaluate_script('Array.from(document.querySelectorAll(\'meta[name="theme-color"][data-theme]\'), meta => [meta.dataset.theme, meta.media])')
  end
end
