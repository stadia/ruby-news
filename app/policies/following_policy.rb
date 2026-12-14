# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# fedipub 0.12에서 빠진 Fedipub::Client::FollowingPolicy를 옮겨 왔다(클라이언트는 fedipub-frontend 젬으로 분리).
class FollowingPolicy < Fedipub::FedipubPolicy
  #: -> bool
  def show?
    in_following?
  end

  #: -> bool
  def destroy?
    in_following?
  end

  #: -> bool
  def accept?
    in_following? && @record.target_actor_id == @user.fedipub_actor.id
  end

  #: -> bool
  def follow?
    create?
  end

  private

  #: -> bool
  def in_following?
    return false unless user_with_actor?

    @record.actor_id == @user.fedipub_actor&.id || @record.target_actor_id == @user.fedipub_actor&.id
  end
end
