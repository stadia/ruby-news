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

  # 지금은 policy_scope를 부르는 곳이 없지만, 쓰게 되면 원본처럼 내 팔로우만 보이게 한다.
  class Scope < Fedipub::FedipubPolicy::Scope
    def resolve
      scope.with_actor(@user.fedipub_actor)
    end
  end

  private

  #: -> bool
  def in_following?
    return false unless user_with_actor?

    @record.actor_id == @user.fedipub_actor&.id || @record.target_actor_id == @user.fedipub_actor&.id
  end
end
