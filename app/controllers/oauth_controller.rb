# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class OauthController < ApplicationController
  include WebOnlyFormats

  skip_before_action :authenticate_user!

  def install
    provider = params[:provider].presence || "slack"

    case provider
    when "slack"
      # slack
      unless Configs::Slack.configured?
        redirect_to oauth_result_path(provider:, success: "false", error: t("oauth.errors.slack_not_configured"))
        return
      end
    when "discord"
      # discord
      unless Configs::Discord.configured?
        redirect_to oauth_result_path(provider:, success: "false", error: t("oauth.errors.discord_not_configured"))
        return
      end
    else
      # 결과 화면은 slack·discord만 연다(라우트 제약). 지원하지 않는 provider는 홈에서 알린다.
      redirect_to root_path, alert: t("oauth.errors.unsupported_provider")
      return
    end

    state = SecureRandom.hex(16)

    authorize_url = case provider
    when "slack"
      session[:slack_oauth_state] = state
      SlackClient.authorize_url(
        client_id: Configs::Slack.client_id.to_s,
        scope: Configs::Slack.install_scope,
        redirect_uri: slack_oauth_callback_url,
        state:
      )
    when "discord"
      session[:discord_oauth_state] = state
      DiscordClient.authorize_url(
        client_id: Configs::Discord.client_id.to_s,
        redirect_uri: discord_oauth_callback_url,
        state:
      )
    end

    redirect_to authorize_url, allow_other_host: true
  end
end
