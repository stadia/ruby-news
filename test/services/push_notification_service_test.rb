# frozen_string_literal: true

require "test_helper"

class PushNotificationServiceTest < ActiveSupport::TestCase
  setup do
    @user = users(:john)
    @subscription = push_subscriptions(:john_browser)
    @service = PushNotificationService.new
  end

  test "설정이 존재하면 WebPush로 발송한다" do
    payload_sent = false
    push_stub = proc do |**kwargs|
      payload_sent = true

      assert_equal @subscription.endpoint, kwargs[:endpoint]
      assert_equal @subscription.p256dh, kwargs[:p256dh]
      assert_equal @subscription.auth, kwargs[:auth]
      expiration = kwargs.dig(:vapid, :expiration)

      assert_equal Configs::WebPush.expiration_seconds, expiration
      assert_operator expiration, :<=, Configs::WebPush::MAX_EXPIRATION_SECONDS
    end

    Configs::WebPush.stub(:configured?, true) do
      Configs::WebPush.stub(:subject, "mailto:admin@example.com") do
        Configs::WebPush.stub(:public_key, "public") do
          Configs::WebPush.stub(:private_key, "private") do
            WebPush.stub(:payload_send, push_stub) do
              @service.notify_user(user: @user, title: "title", body: "body", path: "/articles/test")
            end
          end
        end
      end
    end

    assert payload_sent
    assert_not_nil @subscription.reload.last_sent_at
  end

  test "설정이 없으면 발송하지 않는다" do
    assert_nothing_raised do
      Configs::WebPush.stub(:configured?, false) do
        WebPush.stub(:payload_send, ->(**_kwargs) { raise "should not be called" }) do
          @service.notify_user(user: @user, title: "title", body: "body", path: "/articles/test")
        end
      end
    end
  end

  # 허용 목록이 좁아지기 전에 저장된 구독은 발송하지 않고 삭제한다.
  test "허용 목록 밖 endpoint는 발송하지 않고 구독을 삭제한다" do
    @subscription.update_columns(endpoint: "https://evil.example/push")

    Configs::WebPush.stub(:configured?, true) do
      WebPush.stub(:payload_send, ->(**_kwargs) { flunk "허용 목록 밖으로 발송하면 안 된다" }) do
        @service.notify_user(user: @user, title: "title", body: "body", path: "/articles/test")
      end
    end

    assert_not PushSubscription.exists?(@subscription.id)
  end

  test "410 응답이면 구독을 삭제한다" do
    response = Struct.new(:code, :body).new("410", "expired")
    error = WebPush::ResponseError.new(response, "example.com")

    Configs::WebPush.stub(:configured?, true) do
      Configs::WebPush.stub(:subject, "mailto:admin@example.com") do
        Configs::WebPush.stub(:public_key, "public") do
          Configs::WebPush.stub(:private_key, "private") do
            WebPush.stub(:payload_send, ->(**_kwargs) { raise error }) do
              @service.notify_user(user: @user, title: "title", body: "body", path: "/articles/test")
            end
          end
        end
      end
    end

    assert_not PushSubscription.exists?(@subscription.id)
  end

  test "VAPID public key mismatch 401이면 구독을 삭제한다" do
    response = Struct.new(:code, :body).new("401", "{\"message\":\"VAPID public key mismatch\"}")
    error = WebPush::Unauthorized.new(response, "updates.push.services.mozilla.com")

    Configs::WebPush.stub(:configured?, true) do
      Configs::WebPush.stub(:subject, "mailto:admin@example.com") do
        Configs::WebPush.stub(:public_key, "public") do
          Configs::WebPush.stub(:private_key, "private") do
            WebPush.stub(:payload_send, ->(**_kwargs) { raise error }) do
              @service.notify_user(user: @user, title: "title", body: "body", path: "/articles/test")
            end
          end
        end
      end
    end

    assert_not PushSubscription.exists?(@subscription.id)
  end

  # FCM은 다른 VAPID 키로 만든 구독에 403과 이 문구를 돌려준다(Honeybadger 136306185).
  test "FCM VAPID 자격 증명 불일치 403이면 구독을 삭제한다" do
    body = "the VAPID credentials in the authorization header do not correspond to the credentials used to create the subscriptions.\n"
    error = WebPush::Unauthorized.new(Struct.new(:code, :body).new("403", body), "fcm.googleapis.com")

    deliver_raising(error)

    assert_not PushSubscription.exists?(@subscription.id)
  end

  def deliver_raising(error)
    Configs::WebPush.stub(:configured?, true) do
      WebPush.stub(:payload_send, ->(**_kwargs) { raise error }) do
        @service.notify_user(user: @user, title: "title", body: "body", path: "/articles/test")
      end
    end
  end

  # 구독 문제가 아닌 실패는 구독을 남기고 오류 시각만 기록한 뒤 예외를 다시 던진다.
  {
    "VAPID 불일치가 아닌 401" => -> { WebPush::Unauthorized.new(Struct.new(:code, :body).new("401", "denied"), "example.com") },
    "VAPID 불일치가 아닌 403" => -> { WebPush::Unauthorized.new(Struct.new(:code, :body).new("403", "forbidden"), "fcm.googleapis.com") },
    "404·410이 아닌 응답 오류" => -> { WebPush::ResponseError.new(Struct.new(:code, :body).new("500", "oops"), "example.com") }
  }.each do |label, build_error|
    test "#{label}는 구독을 남기고 last_error_at을 기록한 뒤 다시 던진다" do
      @subscription.update_columns(last_sent_at: nil, last_error_at: nil)
      error = build_error.call

      raised = assert_raises(error.class) { deliver_raising(error) }

      assert_same error, raised
      @subscription.reload

      assert_not_nil @subscription.last_error_at
      assert_nil @subscription.last_sent_at
    end
  end

  [ WebPush::ExpiredSubscription, WebPush::InvalidSubscription ].each do |error_class|
    test "#{error_class.name.demodulize}이면 구독을 삭제한다" do
      deliver_raising(error_class.new(Struct.new(:code, :body).new("410", "gone"), "example.com"))

      assert_not PushSubscription.exists?(@subscription.id)
    end
  end
end
