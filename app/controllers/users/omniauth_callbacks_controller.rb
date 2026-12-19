# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class Users::OmniauthCallbacksController < Devise::OmniauthCallbacksController
  PROVIDER_NAMES = {
    "google_oauth2" => "Google",
    "apple" => "Apple",
    "github" => "GitHub"
  }.freeze

  layout -> { Components::Layout }

  before_action :verify_google_config, only: :google_oauth2
  before_action :verify_apple_config, only: :apple
  before_action :verify_github_config, only: :github

  def google_oauth2
    handle_oauth_callback
  end

  def apple
    handle_oauth_callback
  end

  def github
    handle_oauth_callback
  end

  private

  def verify_google_config
    return if Configs::GoogleOauth.configured?

    redirect_to new_user_session_path, alert: t("users.omniauth_callbacks.not_configured", provider: "Google")
  end

  def verify_apple_config
    return if Configs::AppleOauth.configured?

    redirect_to new_user_session_path, alert: t("users.omniauth_callbacks.not_configured", provider: "Apple")
  end

  def verify_github_config
    return if Configs::GithubOauth.configured?

    redirect_to new_user_session_path, alert: t("users.omniauth_callbacks.not_configured", provider: "GitHub")
  end

  # 콜백 결과에 따라 가입 세션을 저장·정리하고 로그인 또는 가입 화면으로 이동한다.
  def handle_oauth_callback
    result = oauth_callback_result

    case result
    when OauthAccounts::Callbacks::SignIn
      session.delete(:oauth_signup)
      # 미확인 계정을 sign_in하면 Devise FailureApp이 저장된 return_to를 콜백 주소로 덮어쓴다. 먼저 돌려보낸다.
      unless result.user.active_for_authentication?
        return redirect_to new_user_session_path, alert: t(result.user.inactive_message, scope: "devise.failure")
      end

      sign_in(resource_name, result.user)
      # 로그인 화면(SpaController#remember_return_to)이 같은 출처로 검증해 저장한 경로. HTML 요청이라 Devise가 읽으면서 지운다.
      redirect_to stored_location_for(resource_name) || root_path, notice: t("devise.omniauth_callbacks.success", kind: provider_name)
    when OauthAccounts::Callbacks::CompleteSignup
      session[:oauth_signup] = result.signup_payload
      redirect_to new_user_oauth_registration_path
    else
      # handle_callback의 sum type에 새 variant가 추가됐을 때 render 없이
      # fall-through해 MissingExactTemplate 500로 죽는 대신 loudly 실패한다.
      raise ArgumentError, "unexpected callback result: #{result.class}"
    end
  rescue KeyError, ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique => e
    logger.warn("[OAuth callback failure] provider=#{provider_name} error=#{e.class}: #{e.message}")
    redirect_to new_user_session_path, alert: t("devise.omniauth_callbacks.failure", kind: provider_name, reason: "OAuth 인증 처리 실패")
  end

  # 미들웨어의 인증 정보를 HTTP 세션에 의존하지 않는 콜백 함수에 전달한다.
  #: () -> untyped
  def oauth_callback_result
    OauthAccounts::Callbacks.handle_callback(auth: request.env["omniauth.auth"])
  end

  def provider_name
    provider = request.env.dig("omniauth.auth", "provider").to_s
    PROVIDER_NAMES.fetch(provider, provider.humanize.presence || "OAuth")
  end
end
