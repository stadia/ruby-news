# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 프로필 팔로워·팔로잉 탭의 수락·거절·언팔로우. 동작은 HTML FollowingsController와 같다.
class Api::V1::FollowingsController < Api::V1::BaseController
  include Pundit::Authorization

  before_action :set_following

  rescue_from Pundit::NotAuthorizedError do
    render json: { error: "forbidden" }, status: :forbidden
  end

  def accept
    @following.with_lock do
      if @following.pending?
        follow_activity = @following.follow_activity
        return render json: { error: "accept_failed" }, status: :unprocessable_entity unless follow_activity && @following.accept!(follow_activity:)
      end
    end

    render json: { following: FollowItemSerializer.new(@following, params: { direction: :followers }).serializable_hash }
  end

  def destroy
    @following.destroy
    head :no_content
  end

  private

  def set_following
    @following = Fedipub::Following.find_param(params[:id])
    authorize @following, policy_class: Fedipub::Client::FollowingPolicy
  end

  def pundit_user
    current_user
  end
end
