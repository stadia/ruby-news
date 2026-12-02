# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 웹(HTML) 로그인 전용. JSON/JWT 발급은 Api::V1::Auth::SessionsController가 맡는다.
class Users::SessionsController < Devise::SessionsController
  layout -> { Components::Layout }

  def new
    redirect_to root_url and return if user_signed_in?
    remember_return_to
    render Views::Sessions::New.new
  end

  private

  def remember_return_to
    target = params[:return_to]
    return unless target.is_a?(String) && target.start_with?("/")
    return if target.start_with?("//") || target.match?(/[[:cntrl:]\\]/)

    store_location_for(:user, target)
  end
end
