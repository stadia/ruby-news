# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# JWT 발급/폐기 전용 세션 엔드포인트. Devise::SessionsController를 상속해
# 파라미터 인증·로그아웃 처리 로직을 그대로 재사용하고, 응답만 JSON으로 바꾼다.
# 액세스 토큰(JWT)은 devise-jwt가 dispatch_requests 매칭으로 Authorization
# 헤더에 실어주므로 여기서는 리프레시 토큰만 직접 발급한다.
class Api::V1::Auth::SessionsController < Devise::SessionsController
  skip_before_action :verify_authenticity_token, if: :skip_csrf_for_session_endpoint?
  # create는 Devise가 `allow_params_authentication!`와 `warden.authenticate!`로
  # 파라미터 인증을 수행하므로 ApplicationController의 인증 callback과 중복되지 않게 제외한다.
  skip_before_action :authenticate_user!, only: :create

  # 키가 회원 ID인 RateLimiting은 로그인 전이라 맞지 않아, 이메일·IP로 센다.
  rate_limit to: 10, within: 15.minutes, by: :login_email_key, with: :render_login_rate_limited, name: "login-email", only: :create
  rate_limit to: 50, within: 15.minutes, by: :login_ip_key, with: :render_login_rate_limited, name: "login-ip", only: :create
  # CF-Connecting-IP는 Cloudflare가 덮어쓰기 때문에만 믿는다. 오리진을 직접 치며 헤더를 돌리는 우회는 remote_ip 상한이 막는다.
  rate_limit to: 300, within: 15.minutes, by: :login_remote_ip_key, with: :render_login_rate_limited, name: "login-remote-ip", only: :create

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

  def respond_with(resource, _opts = {})
    response.headers["Cache-Control"] = "no-store"
    return render_session_only_login(resource) if session_only?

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
  #: (User) -> void
  def render_session_only_login(resource)
    request.env.delete(Warden::JWTAuth::Hooks::PREPARED_TOKEN_ENV_KEY)

    render json: {
      user: UserSerializer.new(resource).serializable_hash,
      redirect_to: session.delete("user_return_to") || "/"
    }, status: :ok
  end

  #: () -> bool
  def session_only?
    ActiveModel::Type::Boolean.new.cast(params[:session_only]) || false
  end

  #: () -> String
  def login_email_key
    params.dig(:user, :email).to_s.strip.downcase
  end

  # 서버가 보는 remote_ip는 Cloudflare 엣지라 여러 사용자가 나눠 쓰므로 원 IP 헤더를 먼저 본다.
  # 헤더를 위조해도 이메일 한도는 남는다.
  #: () -> String
  def login_ip_key
    request.headers["CF-Connecting-IP"].presence || request.remote_ip
  end

  #: () -> String
  def login_remote_ip_key
    request.remote_ip
  end

  #: () -> void
  def render_login_rate_limited
    render json: { error: "rate_limited", message: I18n.t("sessions.rate_limited") }, status: :too_many_requests
  end
end
