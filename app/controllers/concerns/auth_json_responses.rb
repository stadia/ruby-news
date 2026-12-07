# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 가입·재설정·확인 API의 공통 응답. 성공 문구는 flash로 세션에 넣어 다음 SPA 셸 로드가 보여 준다
# (Devise는 JSON을 flashing format으로 보지 않아 `set_flash_message!`가 아무것도 하지 않는다).
module AuthJsonResponses
  extend ActiveSupport::Concern

  private

  #: (String, String, ?status: Symbol) -> void
  def render_auth_redirect(path, notice, status: :ok)
    flash[:notice] = notice
    # 운영 세션 저장소(:cache_store)는 쿠키에 세션 ID만 담겨 flash만 써서는 쿠키 값이 바뀌지 않는다.
    # 세션 ID를 갱신해야 공개 셸의 `Vary: Cookie` 캐시 키가 갈려 다음 셸에서 알림이 유실되지 않는다.
    request.session_options[:renew] = true
    response.headers["Cache-Control"] = "no-store"
    render json: { redirect_to: path }, status: status
  end

  #: (ActiveModel::Errors) -> void
  def render_auth_validation_failed(errors)
    response.headers["Cache-Control"] = "no-store"
    render json: { error: "validation_failed", messages: errors.full_messages, fields: errors.to_hash },
           status: :unprocessable_content
  end
end
