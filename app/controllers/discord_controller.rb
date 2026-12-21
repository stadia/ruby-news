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
    return if redirect_unready_callback?("discord", Configs::Discord, settings: "client_id/client_secret/bot_token",
                                                                       not_configured_key: "oauth.errors.discord_not_configured")

    client_id = Configs::Discord.client_id.to_s
    oauth = DiscordClient.exchange_code(
      params[:code],
      client_id:,
      client_secret: Configs::Discord.client_secret.to_s,
      redirect_uri: discord_oauth_callback_url
    )
    result = DiscordLinkService.new.call(oauth, client_id:)
    if result.success?
      redirect_to oauth_result_path(provider: "discord", success: "true", channel_name: result.value!.channel_name)
    else
      handle_link_failure(result.failure)
    end
  # 토큰 교환의 ApiError와, 서비스 밖 설정 읽기(Preference 캐시 미스 시 DB)의 AR 오류를 받는다.
  # 서비스 안의 AR 오류는 DiscordLinkService가 Failure([:callback_failed, e])로 바꿔 돌려준다.
  rescue DiscordClient::ApiError, ActiveRecord::ActiveRecordError => e
    redirect_callback_failure("discord", e)
  end

  private

  #: (untyped failure) -> void
  def handle_link_failure(failure)
    if failure == :missing_target
      redirect_to oauth_result_path(provider: "discord", success: "false", error: t("oauth.errors.discord_missing_webhook"))
      return
    end

    reason, error = failure
    case reason
    when :relink_rejected
      redirect_relink_rejected("discord", error)
    when :callback_failed
      redirect_callback_failure("discord", error)
    else
      # 서비스에 새 Failure 사유를 추가하고 여기를 빠뜨리면 500으로 드러나게 하는 안전망이다.
      raise ArgumentError, "Unknown Discord link failure: #{failure.inspect}"
    end
  end
end
