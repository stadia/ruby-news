# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

require "ipaddr"

# API 로그인/로그아웃 엔드포인트(모바일 JWT + 웹 SPA `session_only` 쿠키 로그인).
# Devise::SessionsController를 상속해 파라미터 인증·로그아웃 처리 로직을 그대로 재사용하고,
# 응답만 JSON으로 바꾼다. 모바일 기본 로그인은 devise-jwt가 Authorization 헤더에 액세스 토큰을 싣고
# 여기서 리프레시 토큰을 발급하며, `session_only` 로그인은 토큰을 지우고 세션 쿠키만 발급한다.
class Api::V1::Auth::SessionsController < Devise::SessionsController
  LOGIN_RATE_LIMIT_WINDOW = 15.minutes

  skip_before_action :verify_authenticity_token, if: :skip_csrf_for_session_endpoint?
  # create는 Devise가 `allow_params_authentication!`와 `warden.authenticate!`로
  # 파라미터 인증을 수행하므로 ApplicationController의 인증 callback과 중복되지 않게 제외한다.
  skip_before_action :authenticate_user!, only: :create

  # 키가 회원 ID인 RateLimiting은 로그인 전이라 맞지 않아, 이메일·IP로 센다.
  # shortcut: trusted_proxies 미등록 상태라 Cloudflare 엣지 IP 공유 시 remote_ip 300 한도에
  # 정상 사용자가 걸릴 수 있고, 성공 로그인도 카운터에 포함된다(trusted_proxies 도입 시 정리).
  rate_limit to: 10, within: LOGIN_RATE_LIMIT_WINDOW, by: :login_email_key, with: :render_login_rate_limited,
             name: "login-email", only: :create, unless: :login_email_blank?
  rate_limit to: 50, within: LOGIN_RATE_LIMIT_WINDOW, by: :login_ip_key, with: :render_login_rate_limited,
             name: "login-ip", only: :create
  # CF-Connecting-IP는 Cloudflare가 덮어쓰기 때문에만 믿는다. 오리진을 직접 치며 헤더를 돌리는 우회는 remote_ip 상한이 막는다.
  rate_limit to: 300, within: LOGIN_RATE_LIMIT_WINDOW, by: :login_remote_ip_key, with: :render_login_rate_limited,
             name: "login-remote-ip", only: :create
  # 이미 로그인된 쿠키 세션이 있으면 Devise가 비밀번호 검증 없이 기존 사용자로 200을 돌려줄 수 있어
  # 횟수 제한 통과 뒤 기존 세션을 비우고 새 자격 증명을 반드시 검증하게 한다.
  before_action :reset_existing_session_for_login, only: :create

  respond_to :json

  # 리프레시 토큰은 모바일 기기마다 따로 있어, Bearer 로그아웃만 전부 폐기한다.
  # 웹 쿠키 로그아웃은 세션만 끝내 다른 기기의 로그인을 끊지 않는다.
  def destroy
    current_user&.refresh_tokens&.active&.update_all(revoked_at: Time.current) if bearer_logout_request?
    super
  end

  private

  def skip_csrf_for_session_endpoint?
    skip_csrf_for_json_write? || bearer_logout_request?
  end

  def bearer_logout_request?
    action_name == "destroy" && request.headers["Authorization"].to_s.start_with?("Bearer ")
  end

  def verify_signed_out_user
    return if request.headers["Authorization"].present? && current_user.present?

    super
  end

  def respond_with(resource, opts = {})
    response.headers["Cache-Control"] = "no-store"
    return render_session_only_login(resource, location: opts[:location]) if session_only?

    _record, raw = RefreshToken.issue(resource)

    render json: {
      user: UserSerializer.new(resource).serializable_hash,
      refresh_token: raw
    }, status: :ok
  end

  def respond_to_on_destroy(non_navigational_status: :no_content)
    head :no_content
  end

  # 웹 SPA는 세션 쿠키만 쓴다. devise-jwt가 준비한 토큰을 지워 Authorization 헤더가 실리지 않게 한다.
  #: (User, ?location: String?) -> void
  def render_session_only_login(resource, location: nil)
    request.env.delete(Warden::JWTAuth::Hooks::PREPARED_TOKEN_ENV_KEY)
    # JSON 요청은 navigational이 아니라 Devise stored_location_for가 값을 읽기만 하고 지우지 않는다.
    # location(= 그 값)이 있어도 세션에서 항상 꺼내 한 번만 쓰이게 한다.
    stored = session.delete("user_return_to")

    render json: {
      user: UserSerializer.new(resource).serializable_hash,
      redirect_to: location.presence || stored || "/"
    }, status: :ok
  end

  #: () -> bool
  def session_only?
    ActiveModel::Type::Boolean.new.cast(params[:session_only]) || false
  end

  # around_action :switch_locale이 create에서 current_user(= warden.authenticate)를
  # rate_limit보다 먼저 부르면 횟수 제한 전에 비밀번호 검증·로그인이 실행된다.
  # create에서는 쿠키·호스트·Accept-Language 로케일만 쓰고 세션 인증을 트리거하지 않는다.
  #: () -> String?
  def user_locale
    return if action_name == "create"

    super
  end

  #: () -> void
  def reset_existing_session_for_login
    warden.logout(:user) if warden.authenticated?(:user)
  end

  #: () -> bool
  def login_email_blank?
    login_email_key.blank?
  end

  #: () -> String
  def login_email_key
    user = params[:user]
    return "" unless user.is_a?(ActionController::Parameters)

    user[:email].to_s.strip.downcase
  end

  # 서버가 보는 remote_ip는 Cloudflare 엣지라 여러 사용자가 나눠 쓰므로 원 IP 헤더를 먼저 본다.
  # IP 형식이 아니거나 다중 값이면 remote_ip로 폴백하고, IPv6는 /64 프리픽스로 정규화한다.
  #: () -> String
  def login_ip_key
    normalize_ip_key(request.headers["CF-Connecting-IP"].presence) || normalize_ip_key(request.remote_ip) || request.remote_ip.to_s
  end

  #: (String?) -> String?
  def normalize_ip_key(raw)
    return if raw.blank?

    ip = IPAddr.new(raw.strip)
    ip.ipv6? ? ip.mask(64).to_s : ip.to_s
  rescue IPAddr::InvalidAddressError
    nil
  end

  #: () -> String
  def login_remote_ip_key
    normalize_ip_key(request.remote_ip) || request.remote_ip.to_s
  end

  #: () -> void
  def render_login_rate_limited
    response.headers["Retry-After"] = LOGIN_RATE_LIMIT_WINDOW.to_i.to_s
    render json: { error: "rate_limited", message: I18n.t("sessions.rate_limited") }, status: :too_many_requests
  end
end
