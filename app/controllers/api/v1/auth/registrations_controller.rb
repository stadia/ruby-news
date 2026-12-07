# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA 가입. Devise::RegistrationsController의 가입 규칙(확인 메일, 활성 계정 세션 로그인)을 그대로 두고 응답만 JSON으로 바꾼다.
class Api::V1::Auth::RegistrationsController < Devise::RegistrationsController
  include AuthRateLimiting
  include AuthJsonResponses

  skip_before_action :verify_authenticity_token, if: :skip_csrf_for_json_write?

  rate_limit to: 10, within: 1.hour, by: :auth_client_ip_key, with: :render_auth_rate_limited,
             name: "signup-ip", only: :create
  rate_limit to: 300, within: 15.minutes, by: :auth_remote_ip_key, with: :render_auth_rate_limited,
             name: "signup-remote-ip", only: :create

  respond_to :json

  def create
    build_resource(sign_up_params)
    resource.signup_host = safe_signup_host
    resource.locale ||= I18n.locale.to_s

    if resource.save
      finish_sign_up
    else
      clean_up_passwords resource
      render_auth_validation_failed(resource.errors)
    end
  end

  protected

  def sign_up_params
    params.expect(user: [ :username, :email, :name, :password, :password_confirmation ])
  end

  private

  #: () -> void
  def finish_sign_up
    if resource.active_for_authentication?
      sign_up(resource_name, resource)
      render_auth_redirect("/", I18n.t("devise.registrations.signed_up"), status: :created)
    else
      expire_data_after_sign_in!
      render_auth_redirect("/", I18n.t(:"signed_up_but_#{resource.inactive_message}", scope: "devise.registrations"), status: :created)
    end
  end

  #: () -> String
  def safe_signup_host
    host = request.host.to_s.downcase
    User::SUPPORTED_SIGNUP_HOSTS.include?(host) ? host : User::SUPPORTED_SIGNUP_HOSTS.first
  end
end
