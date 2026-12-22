# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# Discord OAuth 응답으로 guild 채널을 연동한다. 토큰 교환이 성공하면 Discord는 이미 webhook을
# 만든 상태라, 연동이 실패하면 새 webhook을 정리해 사용자 서버에 남지 않게 한다.
# 재연동으로 webhook이 바뀌면 최상위 트랜잭션이 커밋된 뒤 이전 webhook도 정리한다.
# 반환값은 Success(DiscordChannel) 또는 Failure(:missing_target | [:relink_rejected, error] | [:callback_failed, error])다.
class DiscordLinkService < OperationService
  # 대상 누락·DiscordClient::ApiError·RelinkRejected·ActiveRecordError로 실패하면 새 webhook을 정리한 뒤
  # Failure를 돌려준다. 그 밖의 예외는 정리 없이 그대로 전파된다.
  # 성공하면 교체된 이전 webhook을 최상위 트랜잭션 커밋 뒤에 정리한다(롤백되면 정리하지 않는다).
  #: (Hash[Symbol, untyped] oauth, client_id: String) -> Dry::Monads::Result
  def call(oauth, client_id:)
    step validate_target(oauth)
    step verify_oauth_target(oauth, client_id:)
    step persist_channel(oauth)
  end

  private

  #: (Hash[Symbol, untyped] oauth) -> Dry::Monads::Result
  def validate_target(oauth)
    return Success(oauth) if oauth[:guild].present? && oauth[:webhook].present?

    logger.warn("Discord OAuth response is missing its target guild=#{oauth[:guild].present?} webhook=#{oauth[:webhook].present?}")
    cleanup_unused_webhook(oauth)
    Failure(:missing_target)
  end

  #: (Hash[Symbol, untyped] oauth, client_id: String) -> Dry::Monads::Result
  def verify_oauth_target(oauth, client_id:)
    DiscordClient.verify_oauth_target!(oauth, client_id:)
    Success(oauth)
  rescue DiscordClient::ApiError => e
    cleanup_unused_webhook(oauth)
    Failure([ :callback_failed, e ])
  end

  #: (Hash[Symbol, untyped] oauth) -> Dry::Monads::Result
  def persist_channel(oauth)
    guild = oauth[:guild]
    webhook = oauth[:webhook]
    channel = DiscordChannel.find_or_initialize_by(remote_id: guild[:id])
    NotificationChannelLinks.link!(channel, channel_id: webhook[:channel_id], name: guild[:name],
                                            webhook_url: webhook_url(oauth), channel_name: webhook[:name].presence || "unknown") do |previous_url|
      ActiveRecord.after_all_transactions_commit { cleanup_unused_webhook(oauth, previous_url) }
    end
    Success(channel)
  rescue NotificationChannel::RelinkRejected => e
    cleanup_unused_webhook(oauth)
    Failure([ :relink_rejected, e ])
  rescue ActiveRecord::ActiveRecordError => e
    cleanup_unused_webhook(oauth)
    Failure([ :callback_failed, e ])
  end

  # 신규 연동 실패와 커밋된 교체 모두에서 미사용 webhook만 정리한다.
  # Discord 형식의 URL로만 DELETE를 보내고, 폐기된 채널을 포함해 같은 webhook id를 저장한
  # 채널이 있으면(API 버전 형식이 달라도) 지우지 않는다.
  # 정리 실패는 원래 오류를 가리거나 커밋된 연동을 실패로 만들지 않도록 로그만 남긴다.
  # 예외 메시지에는 토큰이 든 URL이 섞일 수 있어 로그에는 webhook·guild id, 예외 클래스,
  # 토큰 없는 삭제 실패 사유(WebhookDeleteFailed#reason)만 쓴다.
  # URL이 있는데 Discord 형식이 아니면 지울 수 없으므로 생략했다는 사실을 남긴다.
  #: (Hash[Symbol, untyped] oauth, ?untyped url) -> void
  def cleanup_unused_webhook(oauth, url = webhook_url(oauth))
    webhook_id = DiscordClient.webhook_id(url)
    unless webhook_id
      logger.warn("Skipped Discord webhook cleanup guild=#{guild_id(oauth)}: not a Discord webhook URL") if url.present?
      return
    end

    # 대소문자를 구분하는 LIKE(토큰은 대소문자를 가린다). SQL 문자열을 조립하지 않도록 Arel로 만든다.
    patterns = DiscordClient.webhook_url_like_patterns(webhook_id)
    return if DiscordChannel.where(DiscordChannel.arel_table[:webhook_url].matches_any(patterns, nil, true)).exists?

    DiscordClient.delete_webhook(url)
  rescue StandardError => e
    reason = e.is_a?(DiscordClient::WebhookDeleteFailed) ? " (#{e.reason})" : ""
    logger.warn("Failed to cleanup Discord webhook id=#{webhook_id} guild=#{guild_id(oauth)}: #{e.class}#{reason}")
  end

  #: (Hash[Symbol, untyped] oauth) -> untyped
  def guild_id(oauth)
    guild = oauth[:guild]
    guild.is_a?(Hash) ? guild[:id] : nil
  end

  #: (Hash[Symbol, untyped] oauth) -> untyped
  def webhook_url(oauth)
    webhook = oauth[:webhook]
    webhook.is_a?(Hash) ? webhook[:url] : nil
  end
end
