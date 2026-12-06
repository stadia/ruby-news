# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class SlackController < ApplicationController
  include OauthStateVerification
  include OauthCallbackFailures

  protect_from_forgery except: [ :events, :callback ]
  skip_before_action :authenticate_user!, only: [ :events, :callback ]
  before_action :verify_slack_signature, only: [ :events ]

  def callback
    return redirect_invalid_state("slack") unless valid_oauth_state?(:slack_oauth_state)
    return if redirect_unready_callback?("slack", Configs::Slack, settings: "client_id/client_secret",
                                                                   not_configured_key: "oauth.errors.slack_not_configured")

    oauth = SlackClient.exchange_code(
      params[:code],
      client_id: Configs::Slack.client_id.to_s,
      client_secret: Configs::Slack.client_secret.to_s,
      redirect_uri: slack_oauth_callback_url
    )
    SlackClient.verify_oauth_target!(oauth)
    team = oauth.fetch("team")
    incoming_webhook = oauth.fetch("incoming_webhook")

    # 성공 화면이 채널 이름을 쓰므로 channel은 nil이 되지 않게 잠금 밖에서 만든다.
    # find_or_initialize_by는 읽기만 하고, 쓰기는 NotificationChannelLinks.link!가 잠근다.
    channel = SlackChannel.find_or_initialize_by(remote_id: team.fetch("id"))
    NotificationChannelLinks.link!(channel, channel_id: incoming_webhook.fetch("channel_id"), name: team.fetch("name"),
                                            webhook_url: incoming_webhook.fetch("url"), channel_name: incoming_webhook.fetch("channel"))

    redirect_to oauth_result_path(provider: "slack", success: "true", channel_name: channel.channel_name)
  rescue NotificationChannel::RelinkRejected => e
    redirect_relink_rejected("slack", e)
  rescue KeyError, SlackClient::ApiError, ActiveRecord::ActiveRecordError => e
    redirect_callback_failure("slack", e)
  end

  def events
    if params[:type] == "url_verification"
      render json: { challenge: params[:challenge] }
    else
      head :ok
    end
  end

  private

  def verify_slack_signature
    timestamp = request.headers["X-Slack-Request-Timestamp"]
    signature = request.headers["X-Slack-Signature"]
    signing_secret = Configs::Slack.signing_secret

    return head :unauthorized if timestamp.blank? || signature.blank?
    return head :unauthorized if signing_secret.blank?
    return head :unauthorized if (Time.zone.now.to_i - timestamp.to_i).abs > 300

    sig_basestring = "v0:#{timestamp}:#{request.raw_post}"
    my_signature = "v0=" + OpenSSL::HMAC.hexdigest("SHA256", signing_secret, sig_basestring)

    head :unauthorized unless ActiveSupport::SecurityUtils.secure_compare(my_signature, signature)
  end
end
