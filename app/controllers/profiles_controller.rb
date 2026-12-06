# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class ProfilesController < ApplicationController
  include WebOnlyFormats
  include Pagy::Method

  before_action :set_user
  before_action :require_own_profile, only: [ :likes, :followers, :following ]

  def followers
    actor = @user.fedipub_actor
    @follow_actors = actor ? actor.following_followers.to_a : []
    render_activity_page(:followers)
  end

  def following
    actor = @user.fedipub_actor
    @follow_actors = actor ? actor.following_follows.to_a : []
    render_activity_page(:following)
  end

  def likes
    @pagy, page_likes = pagy(:offset, Like.for_actor(@user.fedipub_actor))

    @likeables = ProfileActivity.resolve(page_likes.pluck(:likeable_type, :likeable_id))
    render_activity_page(:likes)
  end

  private

    def set_user
      @user = User.find_by!(username: params[:username])
    end

    def render_activity_page(tab)
      if turbo_frame_request?
        render activity_list_component(tab)
      else
        render_show_with_activity(active_tab: tab)
      end
    end

    #: (Symbol) -> Views::Base
    def activity_list_component(tab)
      case tab
      when :likes
        Views::Profiles::LikeList.new(user: @user, likeables: @likeables, pagy: @pagy)
      when :followers
        Views::Profiles::FollowList.new(user: @user, followings: @follow_actors, type: :followers)
      when :following
        Views::Profiles::FollowList.new(user: @user, followings: @follow_actors, type: :following)
      else
        raise ArgumentError, "Unknown tab: #{tab}"
      end
    end

    def render_show_with_activity(active_tab:)
      actor = @user.fedipub_actor
      render Views::Profiles::Show.new(
        user: @user,
        actor: actor,
        followers_count: actor&.followers&.count || 0,
        following_count: actor&.follows&.count || 0,
        active_tab: active_tab,
        likeables: @likeables,
        pagy: @pagy,
        follow_actors: @follow_actors
      )
    end

    def require_own_profile
      unless current_user == @user
        redirect_to(user_profile_base_path(username: @user.username),
                    alert: "본인만 볼 수 있습니다")
      end
    end
end
