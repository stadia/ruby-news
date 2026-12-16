# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class PushNotificationService < OperationService
  # 구독을 만든 VAPID 키와 발송 키가 다르다는 응답(상태 코드, 본문 문구). 키를 바꾼 뒤에는 그 구독으로 다시 보낼 수 없다.
  # 호스트는 보지 않는다. 주석의 공급자는 문구의 출처다. FCM 문구는 단수·복수(subscription[s]) 모두 맞도록 끝을 자른다.
  VAPID_KEY_MISMATCH = [
    [ 401, "VAPID public key mismatch" ].freeze, # Mozilla autopush
    [ 403, "do not correspond to the credentials used to create the subscription" ].freeze # FCM
  ].freeze #: Array[[Integer, String]]
  private_constant :VAPID_KEY_MISMATCH

  #: (user: User, title: String, body: String, path: String) -> Dry::Monads::Result
  def call(user:, title:, body:, path:)
    step validate_push_configured(user:, title:, body:, path:)

    payload = build_payload(title: title, body: body, path: path)
    step deliver_to_subscriptions(user:, payload:)
  end

  #: (user: User, title: String, body: String, path: String) -> Dry::Monads::Result
  def notify_user(user:, title:, body:, path:)
    call(user:, title:, body:, path:)
  end

  protected

  # Dry::Operation의 call에서 return Failure(...)를 직접 반환하면 Success(Failure(...))로 감싸지므로
  # guard clause는 반드시 step으로 호출되는 별도 메서드에 위치시킨다.
  #: (user: User, title: String, body: String, path: String) -> Dry::Monads::Result
  def validate_push_configured(user:, title:, body:, path:)
    unless Configs::WebPush.configured?
      logger.warn "PushNotificationService: VAPID keys not configured"
      return Failure(:web_push_not_configured)
    end
    Success(user:, title:, body:, path:)
  end

  private

  #: (user: User, payload: String) -> Dry::Monads::Result
  def deliver_to_subscriptions(user:, payload:)
    subscriptions = user.push_subscriptions.to_a

    if subscriptions.empty?
      logger.info "PushNotificationService: user #{user.id} has no push subscriptions"
      return Failure(:no_subscriptions)
    end

    logger.info "PushNotificationService: delivering to #{subscriptions.size} subscription(s) for user #{user.id}"

    subscriptions.each do |subscription|
      send_single(subscription:, payload:)
    end

    Success(true)
  end

  #: (title: String, body: String, path: String) -> String
  def build_payload(title:, body:, path:)
    {
      title: title,
      options: {
        body: body,
        icon: "/icon.png",
        badge: "/icon.png",
        data: { path: path }
      }
    }.to_json
  end

  #: (subscription: PushSubscription, payload: String) -> void
  def send_single(subscription:, payload:)
    # 허용 목록이 좁아지기 전에 저장된 구독은 검증을 거치지 않았으므로 발송 직전에 다시 확인한다.
    unless subscription.endpoint.match?(PushSubscription::TRUSTED_PUSH_SERVICES)
      return discard_subscription(subscription, :warn, "endpoint not trusted")
    end

    push(subscription, payload)
    subscription.update_columns(last_sent_at: Time.current, last_error_at: nil)
    logger.info "PushNotificationService: sent to subscription #{subscription.id} (endpoint: #{subscription.endpoint.truncate(60)})"
  rescue WebPush::ExpiredSubscription, WebPush::InvalidSubscription => e
    discard_subscription(subscription, :info, "expired/invalid (#{e.class})")
  rescue WebPush::Unauthorized => e
    if vapid_key_mismatch?(e)
      discard_mismatched_subscription(subscription, e)
    else
      raise_delivery_error(subscription, "unauthorized", e)
    end
  rescue WebPush::ResponseError => e
    if subscription_expired?(e)
      discard_subscription(subscription, :info, "expired (HTTP #{e.response&.code})")
    else
      raise_delivery_error(subscription, "response error", e)
    end
  end

  #: (PushSubscription subscription, String payload) -> void
  def push(subscription, payload)
    WebPush.payload_send(
      message: payload,
      endpoint: subscription.endpoint,
      p256dh: subscription.p256dh,
      auth: subscription.auth,
      vapid: {
        subject: Configs::WebPush.subject,
        public_key: Configs::WebPush.public_key,
        private_key: Configs::WebPush.private_key,
        expiration: Configs::WebPush.expiration_seconds
      }
    )
  end

  # 다시 보내도 받을 수 없는 구독이라 지운다. level은 :info나 :warn이다(Sorbet이 RBS 리터럴 타입을 지원하지 않는다).
  #: (PushSubscription subscription, Symbol level, String reason) -> void
  def discard_subscription(subscription, level, reason)
    logger.public_send(level, "PushNotificationService: subscription #{subscription.id} #{reason}, destroying")
    subscription.destroy!
  end

  # 키가 다른 구독은 지우되, 키 설정 실수로 정상 구독이 한꺼번에 지워지는 일을 알아차리도록
  # 처리된 오류로 보고한다(발송은 다음 구독으로 이어간다).
  #: (PushSubscription subscription, WebPush::Unauthorized error) -> void
  def discard_mismatched_subscription(subscription, error)
    status = error.response&.code.to_i
    Rails.error.report(error, handled: true, severity: :warning,
                              context: { subscription_id: subscription.id, status:, host: error.host })
    discard_subscription(subscription, :warn, "VAPID key mismatch (HTTP #{status}, #{error.host})")
  end

  # 구독 문제가 아닌 실패라 구독은 남기고 오류 시각을 기록한 뒤 다시 던진다.
  #: (PushSubscription subscription, String kind, StandardError error) -> bot
  def raise_delivery_error(subscription, kind, error)
    subscription.update_columns(last_error_at: Time.current)
    logger.error "PushNotificationService: #{kind} for subscription #{subscription.id}: #{error.message}"
    raise error
  end

  #: (WebPush::ResponseError error) -> bool
  def subscription_expired?(error)
    status_code = error.response&.code.to_i
    status_code == 404 || status_code == 410
  end

  #: (WebPush::Unauthorized error) -> bool
  def vapid_key_mismatch?(error)
    status_code = error.response&.code.to_i
    response_body = error.response&.body.to_s

    VAPID_KEY_MISMATCH.any? { |code, marker| status_code == code && response_body.include?(marker) }
  end
end
