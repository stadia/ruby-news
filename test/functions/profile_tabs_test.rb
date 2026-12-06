# frozen_string_literal: true

require "test_helper"

class ProfileTabsTest < ActiveSupport::TestCase
  test "공개 탭과 본인 전용 탭은 겹치지 않고 합집합이 ALL과 같다" do
    assert_empty ProfileTabs::PUBLIC & ProfileTabs::OWN_ONLY
    assert_equal ProfileTabs::ALL, ProfileTabs::PUBLIC + ProfileTabs::OWN_ONLY
  end

  test "활동 탭과 팔로우 탭은 겹치지 않고 합집합이 ALL과 같다" do
    assert_empty ProfileTabs::ACTIVITY & ProfileTabs::FOLLOWS
    assert_equal ProfileTabs::ALL, ProfileTabs::ACTIVITY + ProfileTabs::FOLLOWS
  end

  test "own_only?·public?·valid?는 탭 분류를 정확히 판정한다" do
    ProfileTabs::OWN_ONLY.each do |tab|
      assert ProfileTabs.own_only?(tab), "#{tab}은 본인 전용이어야 한다"
      assert_not ProfileTabs.public?(tab), "#{tab}은 공개 탭이 아니어야 한다"
      assert ProfileTabs.valid?(tab), "#{tab}은 유효한 탭이어야 한다"
    end

    ProfileTabs::PUBLIC.each do |tab|
      assert ProfileTabs.public?(tab), "#{tab}은 공개 탭이어야 한다"
      assert_not ProfileTabs.own_only?(tab), "#{tab}은 본인 전용이 아니어야 한다"
      assert ProfileTabs.valid?(tab), "#{tab}은 유효한 탭이어야 한다"
    end

    [ nil, "", "unknown" ].each do |invalid|
      assert_not ProfileTabs.own_only?(invalid)
      assert_not ProfileTabs.public?(invalid)
      assert_not ProfileTabs.valid?(invalid)
    end
  end

  test "라우트에 등록된 모든 SPA 프로필 탭이 ProfileTabs::PUBLIC 또는 OWN_ONLY에 속한다" do
    route_tabs = Rails.application.routes.routes.filter_map do |route|
      defaults = route.defaults
      defaults[:tab] if defaults[:controller] == "spa" && defaults[:spa_page] == "profile" && defaults[:tab].present?
    end

    assert_equal ProfileTabs::ALL.sort, route_tabs.sort
    route_tabs.each do |tab|
      assert_operator ProfileTabs.public?(tab), :^, ProfileTabs.own_only?(tab), "#{tab}은 공개/본인 전용 중 정확히 하나에 속해야 한다"
    end
  end

  test "API 프로필 탭 라우트와 UsersController FOLLOW_ASSOCIATIONS가 ProfileTabs와 일치한다" do
    ProfileTabs::ACTIVITY.each do |tab|
      recognized = Rails.application.routes.recognize_path("/api/v1/users/john/#{tab}", method: :get)

      assert_equal "api/v1/users", recognized[:controller]
      assert_equal "activity", recognized[:action]
      assert_equal tab, recognized[:tab]
    end

    ProfileTabs::FOLLOWS.each do |direction|
      recognized = Rails.application.routes.recognize_path("/api/v1/users/john/#{direction}", method: :get)

      assert_equal "api/v1/users", recognized[:controller]
      assert_equal "follows", recognized[:action]
      assert_equal direction, recognized[:direction]
    end

    assert_equal ProfileTabs::FOLLOWS.sort, Api::V1::UsersController::FOLLOW_ASSOCIATIONS.keys.sort
  end
end
