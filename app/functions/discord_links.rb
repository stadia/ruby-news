# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# Discord OAuth 응답으로 guild 채널을 연동한다. 토큰 교환이 성공하면 Discord는 이미 webhook을
# 만든 상태라, 연동이 실패하면 새 webhook을 정리해 사용자 서버에 남지 않게 한다.
# 재연동으로 webhook이 바뀌면 최상위 트랜잭션이 커밋된 뒤 이전 webhook도 정리한다.
module DiscordLinks
  extend FunctionLogger

  # 응답에 연동할 guild나 webhook이 없다. 새 webhook을 정리한 뒤 던진다.
  class MissingTarget < StandardError; end

  class << self
    # 실패하면 DiscordClient::ApiError, NotificationChannel::RelinkRejected,
    # ActiveRecord::ActiveRecordError, MissingTarget을 던진다. 어느 경우든 새 webhook은 정리돼 있다.
    # 성공하면 교체된 이전 webhook을 커밋 뒤에 정리한다(롤백되면 정리하지 않는다).
    #: (Hash[Symbol, untyped] oauth, client_id: String) -> DiscordChannel
    def link!(oauth, client_id:)
      guild = oauth[:guild]
      webhook = oauth[:webhook]
      ensure_target!(oauth)
      DiscordClient.verify_oauth_target!(oauth, client_id:)
      channel = DiscordChannel.find_or_initialize_by(remote_id: guild[:id])
      NotificationChannelLinks.link!(channel, channel_id: webhook[:channel_id], name: guild[:name],
                                              webhook_url: webhook_url(oauth), channel_name: webhook[:name].presence || "unknown") do |previous_url|
        ActiveRecord.after_all_transactions_commit { cleanup_unused_webhook(previous_url) }
      end
      channel
    rescue DiscordClient::ApiError, NotificationChannel::RelinkRejected, ActiveRecord::ActiveRecordError
      cleanup_unused_webhook(webhook_url(oauth))
      raise
    end

    #: (Hash[Symbol, untyped] oauth) -> void
    def ensure_target!(oauth)
      return if oauth[:guild].present? && oauth[:webhook].present?

      logger.warn("Discord OAuth response is missing its target guild=#{oauth[:guild].present?} webhook=#{oauth[:webhook].present?}")
      cleanup_unused_webhook(webhook_url(oauth))
      raise MissingTarget
    end

    #: (Hash[Symbol, untyped] oauth) -> untyped
    def webhook_url(oauth)
      webhook = oauth[:webhook]
      webhook.is_a?(Hash) ? webhook[:url] : nil
    end

    # 신규 연동 실패와 커밋된 교체 모두에서 미사용 webhook만 정리한다.
    # Discord 형식의 URL로만 DELETE를 보내고, 폐기된 채널을 포함해 같은 webhook id를 저장한
    # 채널이 있으면(API 버전 형식이 달라도) 지우지 않는다.
    # 정리 실패는 원래 오류를 가리거나 커밋된 연동을 실패로 만들지 않도록 로그만 남긴다.
    # 예외 메시지에는 토큰이 든 URL이 섞일 수 있어 로그에는 webhook id, 예외 클래스,
    # 토큰 없는 삭제 실패 사유(WebhookDeleteFailed#reason)만 쓴다.
    #: (untyped webhook_url) -> void
    def cleanup_unused_webhook(webhook_url)
      webhook_id = DiscordClient.webhook_id(webhook_url)
      return unless webhook_id

      # 대소문자를 구분하는 LIKE(토큰은 대소문자를 가린다). SQL 문자열을 조립하지 않도록 Arel로 만든다.
      patterns = DiscordClient.webhook_url_like_patterns(webhook_id)
      return if DiscordChannel.where(DiscordChannel.arel_table[:webhook_url].matches_any(patterns, nil, true)).exists?

      DiscordClient.delete_webhook(webhook_url)
    rescue StandardError => e
      reason = e.is_a?(DiscordClient::WebhookDeleteFailed) ? " (#{e.reason})" : ""
      logger.warn("Failed to cleanup Discord webhook id=#{webhook_id}: #{e.class}#{reason}")
    end
  end
end
