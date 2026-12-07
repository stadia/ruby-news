# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

require "ipaddr"

# /api/v1/auth 컨트롤러의 횟수 제한 키와 429 응답. 한도는 각 컨트롤러가 `rate_limit`으로 선언한다.
# 키가 회원 ID인 RateLimiting은 로그인 전이라 맞지 않아, 이메일·IP로 센다.
module AuthRateLimiting
  extend ActiveSupport::Concern

  private

  #: () -> bool
  def auth_email_blank?
    auth_email_key.blank?
  end

  #: () -> String
  def auth_email_key
    user = params[:user]
    return "" unless user.is_a?(ActionController::Parameters)

    user[:email].to_s.strip.downcase
  end

  # 서버가 보는 remote_ip는 Cloudflare 엣지라 여러 사용자가 나눠 쓰므로 원 IP 헤더를 먼저 본다.
  # IP 형식이 아니거나 다중 값이면 remote_ip로 폴백하고, IPv6는 /64 프리픽스로 정규화한다.
  #: () -> String
  def auth_client_ip_key
    normalize_ip_key(request.headers["CF-Connecting-IP"].presence) || normalize_ip_key(request.remote_ip) || request.remote_ip.to_s
  end

  #: () -> String
  def auth_remote_ip_key
    normalize_ip_key(request.remote_ip) || request.remote_ip.to_s
  end

  #: (String?) -> String?
  def normalize_ip_key(raw)
    return if raw.blank?

    ip = IPAddr.new(raw.strip)
    ip.ipv6? ? ip.mask(64).to_s : ip.to_s
  rescue IPAddr::InvalidAddressError
    nil
  end

  #: () -> void
  def render_auth_rate_limited
    render json: { error: "rate_limited", message: I18n.t("auth.rate_limited") }, status: :too_many_requests
  end
end
