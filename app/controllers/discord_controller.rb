# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class DiscordController < ApplicationController
  include OauthStateVerification
  include OauthCallbackFailures

  protect_from_forgery except: [ :callback ]
  skip_before_action :authenticate_user!, only: :callback

  def callback
    return redirect_invalid_state("discord") unless valid_oauth_state?(:discord_oauth_state)
    return if redirect_unready_callback?("discord", Configs::Discord, not_configured_key: "oauth.errors.discord_not_configured")

    client_id = Configs::Discord.client_id.to_s
    oauth = DiscordClient.exchange_code(
      params[:code],
      client_id:,
      client_secret: Configs::Discord.client_secret.to_s,
      redirect_uri: discord_oauth_callback_url
    )
    return redirect_missing_target(oauth) unless oauth[:guild].present? && oauth[:webhook].present?

    channel = DiscordLinks.link!(oauth, client_id:)
    redirect_to oauth_result_path(provider: "discord", success: "true", channel_name: channel.channel_name)
  rescue NotificationChannel::RelinkRejected => e
    redirect_relink_rejected("discord", e)
  rescue DiscordClient::ApiError, ActiveRecord::ActiveRecordError => e
    redirect_callback_failure("discord", e)
  end

  private

  # 교환은 성공해 webhook이 만들어졌을 수 있으므로 정리한 뒤 실패로 보낸다.
  #: (Hash[Symbol, untyped] oauth) -> void
  def redirect_missing_target(oauth)
    logger.warn("Discord OAuth response is missing its target guild=#{oauth[:guild].present?} webhook=#{oauth[:webhook].present?}")
    DiscordLinks.cleanup_new_webhook(DiscordLinks.webhook_url(oauth))
    redirect_to oauth_result_path(provider: "discord", success: "false", error: t("oauth.errors.discord_missing_webhook"))
  end
end
