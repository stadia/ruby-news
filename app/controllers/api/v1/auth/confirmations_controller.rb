# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA 확인 메일 재전송. 이메일 존재·확인 여부와 관계없이 같은 응답을 낸다(paranoid).
class Api::V1::Auth::ConfirmationsController < Devise::ConfirmationsController
  include AuthRateLimiting
  include AuthJsonResponses

  skip_before_action :verify_authenticity_token, if: :skip_csrf_for_json_write?

  rate_limit to: 5, within: 1.hour, by: :auth_email_key, with: :render_auth_rate_limited,
             name: "confirmation-email", only: :create, unless: :auth_email_blank?
  rate_limit to: 20, within: 1.hour, by: :auth_client_ip_key, with: :render_auth_rate_limited,
             name: "confirmation-ip", only: :create
  rate_limit to: 300, within: 15.minutes, by: :auth_remote_ip_key, with: :render_auth_rate_limited,
             name: "confirmation-remote-ip", only: :create

  respond_to :json

  def create
    User.send_confirmation_instructions(email: auth_email_key)
    render_auth_redirect("/", I18n.t("devise.confirmations.send_paranoid_instructions"))
  end
end
