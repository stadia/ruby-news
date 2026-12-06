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
    return if redirect_unready_callback?("slack", Configs::Slack, not_configured_key: "oauth.errors.slack_not_configured")

    oauth = SlackClient.exchange_code(
      params[:code],
      client_id: Configs::Slack.client_id.to_s,
      client_secret: Configs::Slack.client_secret.to_s,
      redirect_uri: slack_oauth_callback_url
    )
    SlackClient.verify_oauth_target!(oauth)
    team = oauth.fetch("team")
    incoming_webhook = oauth.fetch("incoming_webhook")

    # Assigned before the transaction rather than inside it, so `channel` is
    # never nil afterwards. The previous `channel = nil` + `channel&.` pair
    # type-checked but meant a nil would have rendered the success page with a
    # blank channel name -- telling the user Slack was connected when it was
    # not. `find_or_initialize_by` only reads, so it does not need to be in the
    # lock; NotificationChannelLinks.link! takes it for the write.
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
