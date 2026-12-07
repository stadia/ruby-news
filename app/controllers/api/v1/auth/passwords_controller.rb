# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA 비밀번호 재설정. 메일 요청은 이메일 존재 여부와 관계없이 같은 응답을 낸다(paranoid).
class Api::V1::Auth::PasswordsController < Devise::PasswordsController
  include AuthRateLimiting
  include AuthJsonResponses

  skip_before_action :verify_authenticity_token, if: :skip_csrf_for_json_write?

  # shortcut: 이메일 한도(5/1h)는 타인이 이메일을 지정해 소진할 수 있으나 메일 남발 방지를 우선한다.
  rate_limit to: 5, within: 1.hour, by: :auth_email_key, with: :render_auth_rate_limited,
             name: "password-email", only: :create, unless: :auth_email_blank?
  rate_limit to: 20, within: 1.hour, by: :auth_client_ip_key, with: :render_auth_rate_limited,
             name: "password-create-ip", only: :create
  rate_limit to: 300, within: 15.minutes, by: :auth_remote_ip_key, with: :render_auth_rate_limited,
             name: "password-create-remote-ip", only: :create
  rate_limit to: 20, within: 1.hour, by: :auth_client_ip_key, with: :render_auth_rate_limited,
             name: "password-update-ip", only: :update
  rate_limit to: 300, within: 15.minutes, by: :auth_remote_ip_key, with: :render_auth_rate_limited,
             name: "password-update-remote-ip", only: :update

  respond_to :json

  def create
    User.send_reset_password_instructions(email: auth_email_key)
    render_auth_redirect("/login", I18n.t("devise.passwords.send_paranoid_instructions"))
  end

  def update
    self.resource = User.reset_password_by_token(reset_params)
    return render_auth_validation_failed(resource.errors) if resource.errors.any?

    resource.unlock_access! if unlockable?(resource)
    notice = if resource.active_for_authentication?
      sign_in(resource_name, resource)
      "devise.passwords.updated"
    else
      "devise.passwords.updated_not_active"
    end
    render_auth_redirect("/", I18n.t(notice))
  end

  private

  #: () -> ActionController::Parameters
  def reset_params
    params.expect(user: [ :reset_password_token, :password, :password_confirmation ])
  end
end
