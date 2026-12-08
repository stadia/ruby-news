# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 현재 로그인 사용자 프로필 조회·수정과 비밀번호 변경. 웹의 계정 수정 화면
# (Users::RegistrationsController)이 겸하던 동작을 옮겼다.
class Api::V1::AccountController < Api::V1::BaseController
  include AuthJsonResponses
  include AuthRateLimiting

  ACCOUNT_EDIT_PATH = "/account/edit"

  rate_limit to: 20, within: 15.minutes, by: :account_rate_limit_key, with: :render_auth_rate_limited,
             name: "account-update-user", only: :update
  rate_limit to: 10, within: 15.minutes, by: :account_rate_limit_key, with: :render_auth_rate_limited,
             name: "account-password-user", only: :update_password

  def show
    response.headers["Cache-Control"] = "no-store"
    render json: { user: UserSerializer.new(current_user).serializable_hash, links: account_links }
  end

  # multipart(아바타)라 JSON이 아니어서 쿠키 세션은 CSRF 토큰이 필요하다(Bearer는 면제).
  def update
    return render_auth_validation_failed(current_user.errors) unless update_account_with_avatar

    notice = if current_user.pending_reconfirmation?
      I18n.t("devise.registrations.update_needs_confirmation")
    else
      I18n.t("devise.registrations.updated")
    end
    render_auth_redirect(ACCOUNT_EDIT_PATH, notice)
  end

  def update_password
    password_params = params.expect(user: [ :current_password, :password, :password_confirmation ])
    if password_params[:password].to_s.strip.blank?
      current_user.errors.add(:password, :blank)
      return render_auth_validation_failed(current_user.errors)
    end
    unless current_user.update_with_password(password_params)
      if current_user.errors[:current_password].any?
        Rails.logger.warn("[account.password_change_rejected] user_id=#{current_user.id} reason=invalid_current_password")
      end
      return render_auth_validation_failed(current_user.errors)
    end

    bypass_sign_in current_user unless bearer_request? # 쿠키 세션만 새 값으로 유지한다. Bearer 클라이언트에는 로그인 세션을 발급하지 않는다.
    render_auth_redirect(ACCOUNT_EDIT_PATH, I18n.t("devise.registrations.updated"))
  end

  private

  #: () -> bool
  def update_account_with_avatar
    permitted = params.expect(user: [ :email, :name, :avatar, :remove_avatar, :locale, :current_password ])
    avatar = permitted[:avatar]
    if invalid_avatar_upload?(avatar)
      current_user.errors.add(:avatar, "이미지 파일만 업로드할 수 있습니다")
      return false
    end

    remove_avatar = ActiveModel::Type::Boolean.new.cast(permitted[:remove_avatar])
    current_user.assign_attributes(permitted.except(:avatar, :remove_avatar, :current_password))
    return false unless email_change_authorized?(permitted[:current_password])

    detached = User.transaction do
      blob = current_user.detach_avatar if remove_avatar
      current_user.avatar.attach(avatar) if avatar.present?
      raise ActiveRecord::Rollback unless current_user.save

      blob
    end
    return false unless current_user.errors.empty?

    # 파일 삭제는 커밋 뒤에만 한다. 저장이 실패하면 DB는 롤백되는데 파일만 사라지면 아바타가 깨진다.
    detached&.purge_later
    current_user.sync_fedipub_actor_extensions if detached
    true
  end

  # 이메일을 바꾸고 새 주소를 확인하면 비밀번호 재설정 메일도 새 주소로 가므로, 토큰만으로는 바꾸지 못하게 현재 비밀번호를 묻는다.
  #: (String? current_password) -> bool
  def email_change_authorized?(current_password)
    return true unless current_user.email_changed?
    return true if current_user.valid_password?(current_password)

    reason = current_password.blank? ? :blank : :invalid
    Rails.logger.warn("[account.email_change_rejected] user_id=#{current_user.id} reason=#{reason}")
    current_user.errors.add(:current_password, reason)
    false
  end

  #: () -> String
  def account_rate_limit_key
    current_user&.id&.to_s || auth_client_ip_key
  end

  #: (untyped avatar) -> bool
  def invalid_avatar_upload?(avatar)
    return false if avatar.blank?

    !avatar.respond_to?(:original_filename)
  end

  # SPA 헤더용 링크. 백엔드 고유 경로라 계약 필드로 넘긴다.
  #: () -> Hash[Symbol, String]
  def account_links
    {
      feed: feed_path,
      new_article: new_article_path,
      profile: user_profile_path(current_user),
      settings: edit_user_registration_path
    }
  end
end
