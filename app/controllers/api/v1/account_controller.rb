# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 현재 로그인 사용자 프로필 조회. 웹의 계정 수정 화면(Users::RegistrationsController#edit)이
# 겸하던 JSON 응답을 여기로 옮겼다.
class Api::V1::AccountController < Api::V1::BaseController
  def show
    response.headers["Cache-Control"] = "no-store"
    render json: { user: UserSerializer.new(current_user).serializable_hash, links: account_links }
  end

  private

  # SPA 헤더용 링크. 백엔드 고유 경로라 계약 필드로 넘긴다.
  #: () -> Hash[Symbol, String]
  def account_links
    {
      feed: feed_path,
      new_article: new_article_path,
      profile: user_profile_path(current_user),
      settings: edit_user_registration_path,
      logout: destroy_user_session_path
    }
  end
end
