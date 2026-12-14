# frozen_string_literal: true

require "test_helper"

# fedipub 0.12에서 앱으로 옮긴 정책(이전에는 젬의 스펙이 덮었다).
class FollowingPolicyTest < ActiveSupport::TestCase
  setup do
    @following = fedipub_followings(:john_follows_jane)
  end

  test "팔로우 당사자만 보고 끊을 수 있다" do
    assert_predicate FollowingPolicy.new(users(:john), @following), :destroy?
    assert_predicate FollowingPolicy.new(users(:jane), @following), :show?
    assert_not FollowingPolicy.new(users(:admin), @following).destroy?
    assert_not FollowingPolicy.new(nil, @following).show?
  end

  test "수락은 팔로우 대상만 할 수 있다" do
    assert_predicate FollowingPolicy.new(users(:jane), @following), :accept?
    assert_not FollowingPolicy.new(users(:john), @following).accept?
  end

  test "팔로우 요청은 로그인한 사용자만 보낼 수 있다" do
    assert_predicate FollowingPolicy.new(users(:john), Fedipub::Following), :follow?
    assert_not FollowingPolicy.new(nil, Fedipub::Following).follow?
  end

  test "피드는 actor가 있는 사용자만 본다" do
    assert_predicate ActivityPolicy.new(users(:john), nil), :feed?
    assert_not ActivityPolicy.new(nil, nil).feed?
  end

  test "actor 조회는 누구나 할 수 있다" do
    assert_predicate ActorPolicy.new(nil, fedipub_actors(:jane_actor)), :lookup?
  end
end
