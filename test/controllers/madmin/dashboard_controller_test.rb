# frozen_string_literal: true

require "test_helper"

class Madmin::DashboardControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:admin) }

  test "최근 7일 인기 기사와 마지막 집계일을 표시한다" do
    article = articles(:ruby_article)
    ArticleDailyView.create!(article:, host: "ruby-news.dev", viewed_on: Date.yesterday, views: 12)
    ArticleDailyView.create!(article:, host: "ruby-news.jp", viewed_on: Date.yesterday - 1, views: 3)

    get madmin_root_path

    assert_response :success
    assert_select "#popular-articles a[href=?]", madmin_article_path(article)
    assert_select "#popular-articles", text: /15/
    assert_select "#popular-articles", text: /#{Date.yesterday.iso8601}/
  end

  test "집계가 없으면 빈 상태를 표시한다" do
    get madmin_root_path

    assert_response :success
    assert_select "#popular-articles", text: /아직 집계된 조회수가 없습니다/
  end
end
