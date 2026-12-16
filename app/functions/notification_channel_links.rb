# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# Slack·Discord OAuth 콜백이 받은 채널을 NotificationChannel에 연동한다.
module NotificationChannelLinks
  extend FunctionLogger

  class << self
    # 기존 레코드를 잠근 채로 다른 채널로의 교체·삭제된 채널의 복구를 거부한 뒤 저장한다.
    # 관리자가 허용한 채널 교체는 실제 channel_id가 바뀔 때만 소진한다.
    # 거부되면 NotificationChannel::RelinkRejected를 던지고 아무것도 저장하지 않는다(블록도 부르지 않는다).
    # 블록은 저장돼 있던 직전 webhook URL이 있고 새 URL과 다를 때만 그 URL을 받는다.
    # 행 잠금 트랜잭션 안에서 불리므로 블록에서 외부 HTTP를 부르지 말고 커밋 뒤 작업으로 미룬다
    # (예: ActiveRecord.after_all_transactions_commit).
    #: (NotificationChannel channel, channel_id: String, name: String, webhook_url: String, channel_name: String) ?{ (String) -> void } -> void
    def link!(channel, channel_id:, name:, webhook_url:, channel_name:, &block)
      channel.with_lock do
        channel.ensure_relink_allowed!(channel_id)
        previous_webhook_url = channel.persisted? ? channel.webhook_url : nil
        previous_channel_id = channel.channel_id
        channel_changed = channel.persisted? && previous_channel_id != channel_id
        metadata = channel_changed ? channel.metadata.to_h.except(NotificationChannel::CHANNEL_CHANGE_ALLOWED) : channel.metadata
        channel.assign_attributes(name:, webhook_url:, channel_id:, channel_name:, last_verified_at: Time.current, metadata:)
        channel.save!
        if channel_changed
          logger.info("notification_channel relinked with channel_change_allowed remote_id=#{channel.remote_id} " \
                      "previous_channel_id=#{previous_channel_id} channel_id=#{channel_id}")
        end
        block&.call(previous_webhook_url) if previous_webhook_url.present? && previous_webhook_url != webhook_url
      end
    end
  end
end
