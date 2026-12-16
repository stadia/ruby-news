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

    deliver_raising(error)

    assert_not PushSubscription.exists?(@subscription.id)
  end

  test "VAPID public key mismatch 401이면 구독을 삭제한다" do
    response = Struct.new(:code, :body).new("401", "{\"message\":\"VAPID public key mismatch\"}")
    error = WebPush::Unauthorized.new(response, "updates.push.services.mozilla.com")

    deliver_raising(error)

    assert_not PushSubscription.exists?(@subscription.id)
  end

  # FCM은 다른 VAPID 키로 만든 구독에 403과 이 문구를 돌려준다(#1349).
  FCM_MISMATCH_BODY = "the VAPID credentials in the authorization header do not correspond to the credentials used to create the subscriptions.\n"

  test "FCM VAPID 자격 증명 불일치 403이면 구독을 삭제하고 처리된 오류로 보고한다" do
    error = WebPush::Unauthorized.new(Struct.new(:code, :body).new("403", FCM_MISMATCH_BODY), "fcm.googleapis.com")
    reported = []

    result = Rails.error.stub(:report, ->(e, **opts) { reported << [ e, opts ] }) { deliver_raising(error) }

    assert_predicate result, :success?
    assert_not PushSubscription.exists?(@subscription.id)
    assert_equal 1, reported.size
    assert_same error, reported.first[0]
    assert reported.first[1][:handled]
    assert_equal({ subscription_id: @subscription.id, status: 403, host: "fcm.googleapis.com" }, reported.first[1][:context])
  end

  # 불일치 구독 하나가 같은 사용자의 다음 구독 발송을 막지 않는다(#1348).
  test "FCM 불일치 구독을 지운 뒤 같은 사용자의 다음 구독에도 발송한다" do
    healthy = PushSubscription.create!(
      user: @user,
      endpoint: "https://updates.push.services.mozilla.com/wpush/v2/john-second",
      p256dh: @subscription.p256dh,
      auth: @subscription.auth
    )
    mismatch = WebPush::Unauthorized.new(Struct.new(:code, :body).new("403", FCM_MISMATCH_BODY), "fcm.googleapis.com")
    sent = []
    push_stub = lambda do |**kwargs|
      raise mismatch if kwargs[:endpoint] == @subscription.endpoint

      sent << kwargs[:endpoint]
    end

    result = with_web_push_config do
      WebPush.stub(:payload_send, push_stub) do
        @service.notify_user(user: @user, title: "title", body: "body", path: "/articles/test")
      end
    end

    assert_predicate result, :success?
    assert_not PushSubscription.exists?(@subscription.id)
    assert_equal [ healthy.endpoint ], sent
    assert_not_nil healthy.reload.last_sent_at
  end

  # 구독 문제가 아닌 실패는 구독을 남기고 오류 시각만 기록한 뒤 예외를 다시 던진다.
  {
    "VAPID 불일치가 아닌 401" => -> { WebPush::Unauthorized.new(Struct.new(:code, :body).new("401", "denied"), "example.com") },
    "VAPID 불일치가 아닌 403" => -> { WebPush::Unauthorized.new(Struct.new(:code, :body).new("403", "forbidden"), "fcm.googleapis.com") },
    "본문이 없는 403" => -> { WebPush::Unauthorized.new(Struct.new(:code, :body).new("403", nil), "fcm.googleapis.com") },
    # 상태 코드와 문구는 짝으로 맞아야 한다.
    "FCM 문구를 단 401" => -> { WebPush::Unauthorized.new(Struct.new(:code, :body).new("401", FCM_MISMATCH_BODY), "fcm.googleapis.com") },
    "Mozilla 문구를 단 403" => -> { WebPush::Unauthorized.new(Struct.new(:code, :body).new("403", "VAPID public key mismatch"), "updates.push.services.mozilla.com") },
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

  private

  def with_web_push_config(&)
    Configs::WebPush.stub(:configured?, true) do
      Configs::WebPush.stub(:subject, "mailto:admin@example.com") do
        Configs::WebPush.stub(:public_key, "public") do
          Configs::WebPush.stub(:private_key, "private", &)
        end
      end
    end
  end

  def deliver_raising(error)
    with_web_push_config do
      WebPush.stub(:payload_send, ->(**_kwargs) { raise error }) do
        @service.notify_user(user: @user, title: "title", body: "body", path: "/articles/test")
      end
    end
  end
end
