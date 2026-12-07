# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class JsonFailureApp < Devise::FailureApp
  def respond
    if json_request?
      json_error_response
    else
      super
    end
  end

  private

  # 본문 없는 Bearer DELETE는 Content-Type이 비어 format이 HTML로 잡힌다.
  # Authorization 헤더까지 봐야 만료·무효 토큰이 302 로그인 리다이렉트가 아니라
  # 401 JSON으로 떨어져 API 클라이언트가 원인을 알 수 있다.
  def json_request?
    request.format.json? || request.content_type.to_s.include?("json") || bearer_request?
  end

  def bearer_request?
    request.headers["Authorization"].to_s.start_with?("Bearer ")
  end

  def json_error_response
    self.status = 401
    self.content_type = "application/json"
    self.response_body = { error: "unauthorized", reason: failure_reason }.to_json
  end

  # Devise 실패 심볼을 그대로 내리되, 없는 이메일은 계정 존재 여부가 드러나지 않게 invalid로 합친다.
  # warden-jwt_auth는 라이브러리 예외 문장(String)을 넘기므로 고정값으로 바꿔 내부 문구를 숨긴다.
  #: () -> String
  def failure_reason
    message = warden_message || :unauthenticated
    return "invalid_token" unless message.is_a?(Symbol)

    reason = message.to_s
    reason == "not_found_in_database" ? "invalid" : reason
  end
end
