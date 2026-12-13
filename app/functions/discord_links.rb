# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# Discord OAuth 응답으로 guild 채널을 연동한다. 토큰 교환이 성공하면 Discord는 이미 webhook을
# 만든 상태라, 연동이 실패하면 새 webhook을 정리해 사용자 서버에 남지 않게 한다.
module DiscordLinks
  extend FunctionLogger

  # 응답에 연동할 guild나 webhook이 없다. 새 webhook을 정리한 뒤 던진다.
  class MissingTarget < StandardError; end

  class << self
    # 실패하면 DiscordClient::ApiError, NotificationChannel::RelinkRejected,
    # ActiveRecord::ActiveRecordError, MissingTarget을 던진다. 어느 경우든 새 webhook은 정리돼 있다.
    #: (Hash[Symbol, untyped] oauth, client_id: String) -> DiscordChannel
    def link!(oauth, client_id:)
      guild = oauth[:guild]
      webhook = oauth[:webhook]
      ensure_target!(oauth)
      DiscordClient.verify_oauth_target!(oauth, client_id:)
      channel = DiscordChannel.find_or_initialize_by(remote_id: guild[:id])
      NotificationChannelLinks.link!(channel, channel_id: webhook[:channel_id], name: guild[:name],
                                              webhook_url: webhook_url(oauth), channel_name: webhook[:name].presence || "unknown") do |previous_url|
        ActiveRecord.after_all_transactions_commit { cleanup_new_webhook(previous_url) }
      end
      channel
    rescue DiscordClient::ApiError, NotificationChannel::RelinkRejected, ActiveRecord::ActiveRecordError
      cleanup_new_webhook(webhook_url(oauth))
      raise
    end

    #: (Hash[Symbol, untyped] oauth) -> void
    def ensure_target!(oauth)
      return if oauth[:guild].present? && oauth[:webhook].present?

      logger.warn("Discord OAuth response is missing its target guild=#{oauth[:guild].present?} webhook=#{oauth[:webhook].present?}")
      cleanup_new_webhook(webhook_url(oauth))
      raise MissingTarget
    end

    #: (Hash[Symbol, untyped] oauth) -> untyped
    def webhook_url(oauth)
      webhook = oauth[:webhook]
      webhook.is_a?(Hash) ? webhook[:url] : nil
    end

    # 신규 연동 실패와 커밋된 교체 모두에서 미사용 webhook만 정리한다.
    # Discord 형식의 URL로만 DELETE를 보내고, 사이트가 이미 저장해 쓰는 webhook은 지우지 않는다.
    # 정리 실패는 원래 오류를 가리지 않도록 로그만 남긴다. 로그에는 토큰이 아닌 webhook id만 쓴다.
    #: (untyped webhook_url) -> void
    def cleanup_new_webhook(webhook_url)
      return unless DiscordClient.provider_webhook_url?(webhook_url)
      webhook_id = DiscordClient::WEBHOOK_URL_PATTERN.match(webhook_url.to_s)&.[](1)
      return unless webhook_id
      return if DiscordChannel.exists?([ "webhook_url LIKE ? OR webhook_url LIKE ?",
                                         "https://discord.com/api/webhooks/#{webhook_id}/%",
                                         "https://discord.com/api/v10/webhooks/#{webhook_id}/%" ])

      DiscordClient.delete_webhook(webhook_url)
    rescue DiscordClient::ApiError, ActiveRecord::ActiveRecordError => e
      logger.warn("Failed to cleanup Discord webhook id=#{webhook_id}: #{e.class}")
    end
  end
end
