# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 확인 메일의 링크(GET /confirmation)만 맡는다. 재전송 화면은 SPA 셸, 요청은 POST /api/v1/auth/confirmation이다.
class Users::ConfirmationsController < Devise::ConfirmationsController
  def show
    self.resource = resource_class.confirm_by_token(params[:confirmation_token])

    if resource.errors.of_kind?(:email, :already_confirmed)
      target_path = user_signed_in? ? root_path : new_user_session_path
      redirect_to target_path, alert: t("devise.confirmations.already_confirmed")
    elsif resource.errors.empty?
      redirect_to after_confirmation_path_for(resource_name, resource)
    else
      redirect_to new_user_confirmation_path, alert: resource.errors.full_messages.to_sentence
    end
  end
end
