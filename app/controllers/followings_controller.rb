# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class FollowingsController < ApplicationController
  include Pundit::Authorization

  before_action :authenticate_user!
  before_action :set_following, only: [ :accept, :destroy ]
  after_action :verify_authorized, except: [ :new ]

  def new
    actor = Fedipub::Actor.find_or_create_by_federation_url(params.require(:uri))
    skip_authorization
    redirect_to actor_path(actor)
  end

  def create
    @following = build_following
    @following.actor = current_user.fedipub_actor
    authorize @following, policy_class: Fedipub::Client::FollowingPolicy

    persist_following(@following.target_actor)
  end

  def follow
    authorize Fedipub::Following, policy_class: Fedipub::Client::FollowingPolicy

    @following = build_following_from_account
    return render_follow_lookup_error unless @following

    persist_following(@following.target_actor)
  end

  def accept
    respond_with_accept(@following)
  end

  def destroy
    actor = @following.actor
    target_actor = @following.target_actor
    @following.destroy

    respond_with_destroy(actor:, target_actor:)
  end

  private

  def set_following
    @following = Fedipub::Following.find_param(params[:id])
    authorize @following, policy_class: Fedipub::Client::FollowingPolicy
  end

  def following_params
    params.require(:following).permit(:target_actor_id)
  end

  def build_following
    Fedipub::Following.new(following_params)
  end

  def build_following_from_account
    Fedipub::Following.new_from_account(
      params.require(:account),
      actor: current_user.fedipub_actor
    )
  rescue ActiveRecord::RecordNotFound
    nil
  end

  def persist_following(target_actor)
    respond_to do |format|
      if @following.save
        format.html { redirect_to actor_path(current_user.fedipub_actor), notice: "팔로우했습니다." }
        format.turbo_stream { render_follow_actions_stream(target_actor) }
        format.json { render json: { status: @following.status }, status: :created }
      else
        format.html { redirect_to actor_path(current_user.fedipub_actor), alert: "팔로우에 실패했습니다." }
        format.turbo_stream { render_follow_actions_stream(target_actor) }
        format.json { render json: @following.errors, status: :unprocessable_entity }
      end
    end
  end

  def render_follow_lookup_error
    respond_to do |format|
      format.html { redirect_to root_path, alert: "해당 계정을 찾을 수 없습니다." }
      format.turbo_stream { head :unprocessable_entity }
      format.json { render json: { target_actor: [ "does not exist" ] }, status: :unprocessable_entity }
    end
  end

  def respond_with_accept(following)
    follow_activity = following.follow_activity

    respond_to do |format|
      if follow_activity && following.accept!(follow_activity: follow_activity)
        format.html { redirect_to actor_path(following.actor), notice: "팔로우 요청을 수락했습니다." }
        format.turbo_stream { render_follow_actions_stream(following.actor) }
        format.json { render json: { status: following.status }, status: :ok }
      else
        format.html { redirect_to actor_path(following.actor), alert: "팔로우 요청 수락에 실패했습니다." }
        format.turbo_stream { render_follow_actions_stream(following.actor) }
        format.json { render json: following.errors, status: :unprocessable_entity }
      end
    end
  end

  def respond_with_destroy(actor:, target_actor:)
    respond_to do |format|
      format.html { redirect_to actor_path(actor), notice: "팔로우를 취소했습니다." }
      format.turbo_stream { render_follow_actions_stream(target_actor) }
      format.json { head :no_content }
    end
  end

  def render_follow_actions_stream(actor)
    render turbo_stream: follow_actions_stream(actor)
  end

  def follow_actions_stream(actor)
    turbo_stream.replace(
      Views::Followings::FollowActions.dom_id_for(actor),
      Views::Followings::FollowActions.new(actor: actor)
    )
  end

  def pundit_user
    current_user
  end
end
