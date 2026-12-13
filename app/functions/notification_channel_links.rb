# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# Slack·Discord OAuth 콜백이 받은 채널을 NotificationChannel에 연동한다.
module NotificationChannelLinks
  extend FunctionLogger

  class << self
    # 기존 레코드를 잠근 채로 다른 채널로의 교체·삭제된 채널의 복구를 거부한 뒤 저장한다.
    # 관리자가 허용한 채널 교체는 실제 channel_id가 바뀔 때만 소진한다.
    # 거부되면 NotificationChannel::RelinkRejected를 던지고 아무것도 저장하지 않는다.
    #: (NotificationChannel channel, channel_id: String, name: String, webhook_url: String, channel_name: String) ?{ (String) -> void } -> void
    def link!(channel, channel_id:, name:, webhook_url:, channel_name:)
      channel.with_lock do
        channel.ensure_relink_allowed!(channel_id)
        previous_webhook_url = channel.webhook_url
        previous_channel_id = channel.channel_id
        channel_changed = channel.persisted? && previous_channel_id != channel_id
        metadata = channel_changed ? channel.metadata.to_h.except(NotificationChannel::CHANNEL_CHANGE_ALLOWED) : channel.metadata
        channel.assign_attributes(name:, webhook_url:, channel_id:, channel_name:, last_verified_at: Time.current, metadata:)
        channel.save!
        if channel_changed
          logger.info("notification_channel relinked with channel_change_allowed remote_id=#{channel.remote_id} " \
                      "previous_channel_id=#{previous_channel_id} channel_id=#{channel_id}")
        end
        if block_given? && previous_webhook_url.present? && previous_webhook_url != webhook_url
          yield previous_webhook_url
        end
      end
    end
  end
end
