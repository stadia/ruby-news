# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 계정 삭제(UI 없음)만 맡는다. 가입은 SPA 셸과 POST /api/v1/auth/signup, 계정 수정·비밀번호 변경은
# SPA 셸(/account/edit, /account/password)과 /api/v1/account가 맡는다. JSON 조회는 Api::V1::AccountController#show다.
class Users::RegistrationsController < Devise::RegistrationsController
  # Devise 컨트롤러 안의 authenticate_user!는 force 없이 아무것도 하지 않는다. 대신 Devise의 authenticate_scope!
  # (force 인증 + resource 설정)를 건다.
  prepend_before_action :authenticate_scope!, only: :destroy

  def destroy
    resource.destroy!
    Devise.sign_out_all_scopes ? sign_out : sign_out(resource_name)
    redirect_to root_path, status: :see_other, notice: "계정이 삭제되었습니다."
  end
end
