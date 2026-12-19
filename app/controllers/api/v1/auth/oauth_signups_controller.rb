# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA OAuth 가입 마무리. OmniAuth 콜백이 세션에 남긴 `oauth_signup` payload를 읽어 username만 받아 가입시킨다.
class Api::V1::Auth::OauthSignupsController < Api::V1::BaseController
  include AuthJsonResponses

  PROVIDER_NAMES = {
    "google_oauth2" => "Google",
    "apple" => "Apple",
    "github" => "GitHub"
  }.freeze

  skip_before_action :authenticate_user!
  before_action :require_oauth_signup

  def show
    response.headers["Cache-Control"] = "no-store"
    render json: {
      provider: oauth_signup["provider"], name: oauth_signup["name"], email: oauth_signup["email"],
      username: OauthAccounts::Callbacks.suggest_username(name: oauth_signup["name"], email: oauth_signup["email"])
    }
  end

  # 세션의 가입 payload로 등록하고 성공 시 가입 상태를 정리한다.
  def create
    result = OauthAccounts::Registration.register_user(
      signup_payload: oauth_signup, username: params.expect(user: [ :username ])[:username].to_s,
      locale: safe_locale, signup_host: safe_signup_host
    )
    return render_auth_validation_failed(result.user.errors) unless result.success?

    finish_signup(result.user)
  end

  private

  #: () -> untyped
  def oauth_signup
    session[:oauth_signup]
  end

  #: () -> void
  def require_oauth_signup
    return if oauth_signup

    response.headers["Cache-Control"] = "no-store"
    render json: { error: "session_missing", message: I18n.t("users.oauth_signup.session_missing") }, status: :not_found
  end

  #: (User) -> void
  def finish_signup(user)
    provider = oauth_signup["provider"].to_s
    kind = PROVIDER_NAMES.fetch(provider, provider.humanize)
    session.delete(:oauth_signup)
    if user.active_for_authentication?
      sign_in(:user, user)
      # 로그인 화면이 저장한 경로로 돌아간다. JSON 요청은 Devise가 지우지 않아 직접 꺼낸다(Sessions와 같다).
      render_auth_redirect(session.delete("user_return_to") || "/", I18n.t("devise.omniauth_callbacks.success", kind:), status: :created)
    else
      render_auth_redirect("/login", I18n.t("devise.registrations.signed_up_but_unconfirmed"), status: :created)
    end
  end

  #: () -> String
  def safe_locale
    locale = I18n.locale.to_s
    User::SUPPORTED_LOCALES.include?(locale) ? locale : User::SUPPORTED_LOCALES.first
  end

  #: () -> String
  def safe_signup_host
    host = request.host.to_s.downcase
    User::SUPPORTED_SIGNUP_HOSTS.include?(host) ? host : User::SUPPORTED_SIGNUP_HOSTS.first
  end
end
