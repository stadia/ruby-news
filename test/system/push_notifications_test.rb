# frozen_string_literal: true

require "application_system_test_case"

class PushNotificationsTest < ApplicationSystemTestCase
  TEST_VAPID_PUBLIC_KEY = "BEl62iUYgUivxIkv69yViEuiBIa-Ib9-SkvMeAtA3LFgDzkrxZJjSgSnfckjBJuBkr3qBUYIHBQFLXYp5Nksh8U"

  setup do
    @user = users(:john)
    login_as @user, scope: :user
  end

  test "저장소 읽기가 차단돼도 푸시 알림 안내가 표시된다" do
    with_push_prompt_page(storage_mode: :block_read) do
      assert_selector "[data-push-notifications-target='modal']:not(.hidden)"
      assert page.evaluate_script("window.__storageAttempts.getItem"), "localStorage 읽기를 시도해야 한다"
      assert_equal [], page.evaluate_script("window.__unhandledErrors")
    end
  end

  # 실제 브라우저가 사이트 데이터를 차단하면 window.localStorage 접근 자체가 SecurityError를 던진다.
  test "저장소 접근 자체가 차단돼도 푸시 알림 안내를 표시하고 닫을 수 있다" do
    with_push_prompt_page(storage_mode: :block_access) do
      assert_selector "[data-push-notifications-target='modal']:not(.hidden)"

      click_button I18n.t("push_notifications.prompt_modal.later")

      assert_selector "[data-push-notifications-target='modal'].hidden", visible: :all
      assert page.evaluate_script("window.__storageAttempts.access"), "localStorage 접근을 시도해야 한다"
      assert_equal [], page.evaluate_script("window.__unhandledErrors")
    end
  end

  test "저장소 쓰기가 차단돼도 푸시 알림 안내를 닫을 수 있다" do
    with_push_prompt_page(storage_mode: :block_write) do
      assert_selector "[data-push-notifications-target='modal']:not(.hidden)"

      click_button I18n.t("push_notifications.prompt_modal.later")

      assert_selector "[data-push-notifications-target='modal'].hidden", visible: :all
      assert page.evaluate_script("window.__storageAttempts.setItem"), "localStorage 쓰기를 시도해야 한다"
      assert_equal [], page.evaluate_script("window.__unhandledErrors")
      refute page.evaluate_script(<<~JS)
        (() => {
          const el = document.querySelector('[data-controller~="push-notifications"]');
          return window.Stimulus.getControllerForElementAndIdentifier(el, 'push-notifications').shouldPrompt();
        })()
      JS

      # 같은 문서 안의 Turbo 이동 뒤 새 컨트롤러에서도 닫은 시각(메모리)이 유지된다.
      page.execute_script("window.__sameDocument = true; Turbo.visit(location.href)")

      assert_selector "[data-push-notifications-target='modal'].hidden", visible: :all
      assert page.evaluate_script("window.__sameDocument"), "Turbo 이동이어야 한다"
      assert_no_selector "[data-push-notifications-target='modal']:not(.hidden)"
    end
  end

  test "저장소 삭제가 차단돼도 푸시 알림 구독 활성화가 중단되지 않는다" do
    with_push_prompt_page(storage_mode: :block_remove) do
      assert_selector "[data-push-notifications-target='modal']:not(.hidden)"

      click_button I18n.t("push_notifications.prompt_modal.enable")

      assert_selector "[data-push-notifications-target='modal'].hidden", visible: :all
      assert page.evaluate_script("window.__pushSubscriptionSaved"), "구독 저장 요청이 완료돼야 한다"
      assert page.evaluate_script("window.__storageAttempts.removeItem"), "localStorage 삭제를 시도해야 한다"
      assert_equal [], page.evaluate_script("window.__unhandledErrors")
    end
  end

  private

  def with_push_prompt_page(storage_mode:)
    script = nil
    browser = nil

    Configs::WebPush.stub(:configured?, true) do
      Configs::WebPush.stub(:public_key, TEST_VAPID_PUBLIC_KEY) do
        browser = page.driver.browser
        script = browser.execute_cdp(
          "Page.addScriptToEvaluateOnNewDocument",
          source: push_test_bootstrap_script(storage_mode)
        )
        visit oauth_result_path(provider: "slack", success: "true")
        yield
      end
    end
  ensure
    browser&.execute_cdp("Page.removeScriptToEvaluateOnNewDocument", identifier: script["identifier"]) if script
  end

  def push_test_bootstrap_script(storage_mode)
    <<~JS
      window.__unhandledErrors = [];
      window.__pushSubscriptionSaved = false;
      window.__storageAttempts = { access: false, getItem: false, setItem: false, removeItem: false };

      window.addEventListener("error", (event) => {
        window.__unhandledErrors.push(event.error?.name || event.message || "Error");
      });
      // Stimulus는 액션 예외를 console.error 뒤 window.onerror를 직접 호출해 보고하고,
      // 직접 호출은 "error" 이벤트 리스너를 깨우지 않는다. 앱이 onerror를 바꿔도 기록하도록 감싼다.
      let assignedOnError = null;
      Object.defineProperty(window, "onerror", {
        configurable: true,
        get() {
          return (message, source, line, column, error) => {
            window.__unhandledErrors.push(error?.name || String(message));
            return assignedOnError ? assignedOnError(message, source, line, column, error) : false;
          };
        },
        set(handler) { assignedOnError = handler; }
      });
      window.addEventListener("unhandledrejection", (event) => {
        window.__unhandledErrors.push(event.reason?.name || String(event.reason));
      });

      const fakeSubscription = {
        endpoint: "https://push.example/subscriptions/1",
        expirationTime: null,
        getKey: () => new Uint8Array([1, 2, 3, 4]).buffer,
        unsubscribe: async () => true
      };
      const fakeRegistration = {
        pushManager: {
          getSubscription: async () => null,
          subscribe: async () => fakeSubscription
        }
      };

      Object.defineProperty(navigator, "serviceWorker", {
        configurable: true,
        value: { register: async () => fakeRegistration }
      });
      Object.defineProperty(window, "PushManager", {
        configurable: true,
        value: window.PushManager || function() {}
      });
      Object.defineProperty(window, "Notification", {
        configurable: true,
        value: {
          permission: "default",
          requestPermission: async () => "granted"
        }
      });

      const realFetch = window.fetch.bind(window);
      window.fetch = (input, init) => {
        const url = typeof input === "string" ? input : input?.url || "";
        if (url.includes("/push_subscription")) {
          window.__pushSubscriptionSaved = true;
          return Promise.resolve(new Response("", { status: 201 }));
        }
        return realFetch(input, init);
      };

      const store = new Map();
      const mode = "#{storage_mode}";
      Object.defineProperty(window, "localStorage", {
        configurable: true,
        get() {
          window.__storageAttempts.access = true;
          if (mode === "block_access") throw new DOMException("Blocked", "SecurityError");
          return {
            getItem(key) {
              window.__storageAttempts.getItem = true;
              if (mode === "block_read") throw new DOMException("Blocked", "SecurityError");
              return store.has(key) ? store.get(key) : null;
            },
            setItem(key, value) {
              window.__storageAttempts.setItem = true;
              if (mode === "block_write") throw new DOMException("Blocked", "SecurityError");
              store.set(key, String(value));
            },
            removeItem(key) {
              window.__storageAttempts.removeItem = true;
              if (mode === "block_remove") throw new DOMException("Blocked", "SecurityError");
              store.delete(key);
            }
          };
        }
      });
    JS
  end
end
