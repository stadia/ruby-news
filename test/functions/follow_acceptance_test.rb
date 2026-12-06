# frozen_string_literal: true

require "test_helper"

class FollowAcceptanceTest < ActiveSupport::TestCase
  setup do
    @target = users(:admin) # bot 역할이 없어 팔로우 생성 시 자동 수락되지 않는다.
    @korean_actor = fedipub_actors(:korean_user_actor)
  end

  test "accepts a pending following and creates one Accept activity" do
    following = Fedipub::Following.create!(
      actor: @korean_actor,
      target_actor: @target.fedipub_actor,
      status: :pending
    )

    assert_predicate following.reload, :pending?

    assert_difference -> { Fedipub::Activity.where(action: "Accept", actor: @target.fedipub_actor).count }, 1 do
      assert FollowAcceptance.accept(following)
    end
    assert_predicate following.reload, :accepted?
  end

  test "returns true without creating another Accept activity when already accepted" do
    following = Fedipub::Following.create!(
      actor: @korean_actor,
      target_actor: @target.fedipub_actor,
      status: :accepted
    )

    assert_no_difference -> { Fedipub::Activity.where(action: "Accept").count } do
      assert FollowAcceptance.accept(following)
    end
  end

  test "returns false and keeps pending status when follow_activity is missing" do
    following = Fedipub::Following.create!(
      actor: @korean_actor,
      target_actor: @target.fedipub_actor,
      status: :pending
    )
    following.follow_activity&.destroy!

    assert_no_difference -> { Fedipub::Activity.where(action: "Accept").count } do
      assert_not FollowAcceptance.accept(following)
    end
    assert_predicate following.reload, :pending?
  end

  test "uses the given follow_activity without looking it up again" do
    following = Fedipub::Following.create!(
      actor: @korean_actor,
      target_actor: @target.fedipub_actor,
      status: :pending
    )
    follow_activity = following.follow_activity

    following.stub(:follow_activity, -> { flunk "follow_activity를 다시 조회했습니다" }) do
      assert FollowAcceptance.accept(following, follow_activity:)
    end
    assert_predicate following.reload, :accepted?
  end
end
