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

  test "scope는 내가 팔로우하거나 나를 팔로우한 것만 남긴다" do
    assert_includes FollowingPolicy::Scope.new(users(:jane), Fedipub::Following).resolve, @following
    assert_not_includes FollowingPolicy::Scope.new(users(:admin), Fedipub::Following).resolve, @following
  end
end
