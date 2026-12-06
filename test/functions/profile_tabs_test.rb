# frozen_string_literal: true

require "test_helper"

class ProfileTabsTest < ActionDispatch::IntegrationTest
  test "공개 탭과 본인 전용 탭은 겹치지 않고 합집합이 ALL과 같다" do
    assert_empty ProfileTabs::PUBLIC & ProfileTabs::OWN_ONLY
    assert_equal ProfileTabs::ALL, ProfileTabs::PUBLIC + ProfileTabs::OWN_ONLY
  end

  test "활동 탭과 팔로우 탭은 겹치지 않고 합집합이 ALL과 같다" do
    assert_empty ProfileTabs::ACTIVITY & ProfileTabs::FOLLOWS
    assert_equal ProfileTabs::ALL, ProfileTabs::ACTIVITY + ProfileTabs::FOLLOWS
  end

  test "own_only?는 본인 전용 탭에만 참을 반환한다" do
    ProfileTabs::OWN_ONLY.each do |tab|
      assert ProfileTabs.own_only?(tab), "#{tab}은 본인 전용이어야 한다"
    end

    (ProfileTabs::PUBLIC + [ nil, "", "unknown" ]).each do |tab|
      assert_not ProfileTabs.own_only?(tab), "#{tab.inspect}은 본인 전용이 아니어야 한다"
    end
  end

  test "UsersController FOLLOW_ASSOCIATIONS 키가 ProfileTabs::FOLLOWS와 일치한다" do
    assert_equal ProfileTabs::FOLLOWS.sort, Api::V1::UsersController::FOLLOW_ASSOCIATIONS.keys.sort
  end

  test "모든 본인 전용 탭은 비로그인 요청을 SPA에서는 로그인으로, API에서는 401로 막는다" do
    john = users(:john)

    ProfileTabs::OWN_ONLY.each do |tab|
      get "/@#{john.username}/#{tab}"

      assert_redirected_to new_user_session_path, "SPA /@#{john.username}/#{tab}은 로그인으로 리다이렉트해야 한다"

      get "/api/v1/users/#{john.username}/#{tab}", as: :json

      assert_response :unauthorized, "API /api/v1/users/#{john.username}/#{tab}은 401이어야 한다"
    end
  end

  test "모든 본인 전용 탭은 타인 로그인 요청을 SPA에서는 프로필로, API에서는 403으로 막는다" do
    john = users(:john)
    sign_in users(:jane)

    ProfileTabs::OWN_ONLY.each do |tab|
      get "/@#{john.username}/#{tab}"

      assert_redirected_to user_profile_base_path(username: john.username), "SPA /@#{john.username}/#{tab}은 프로필로 리다이렉트해야 한다"

      get "/api/v1/users/#{john.username}/#{tab}", as: :json

      assert_response :forbidden, "API /api/v1/users/#{john.username}/#{tab}은 403이어야 한다"
    end
  end

  test "모든 공개 탭은 비로그인 요청에 SPA와 API 모두 200으로 응답한다" do
    john = users(:john)

    ProfileTabs::PUBLIC.each do |tab|
      get "/@#{john.username}/#{tab}"

      assert_response :success, "SPA /@#{john.username}/#{tab}은 200이어야 한다"

      get "/api/v1/users/#{john.username}/#{tab}", as: :json

      assert_response :success, "API /api/v1/users/#{john.username}/#{tab}은 200이어야 한다"
    end
  end
end
