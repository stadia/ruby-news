# frozen_string_literal: true

require "test_helper"

class ProfilesActivityTabsTest < ActionDispatch::IntegrationTest
  # 공개 탭은 SPA 셸이라 activity-list frame 안에서 받으면 "Content missing"이 된다.
  test "본인 전용 탭 화면에서 공개 탭 링크는 frame 밖 전체 방문, 본인 전용 탭은 activity-list frame이다" do
    sign_in users(:john)

    get "/@john/followers"

    assert_response :success
    %w[posts comments blog boosts].each do |tab|
      assert_select %(a[href="/@john/#{tab}"][data-turbo-frame="_top"])
    end
    %w[followers following likes].each do |tab|
      assert_select %(a[href="/@john/#{tab}"][data-turbo-frame="activity-list"])
    end
  end
end
