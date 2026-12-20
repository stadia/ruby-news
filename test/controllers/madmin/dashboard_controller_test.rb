# frozen_string_literal: true

require "test_helper"

class Madmin::DashboardControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:admin) }

  test "최근 7일 인기 기사와 마지막 집계일을 표시한다" do
    article = articles(:ruby_article)
    day = Date.yesterday
    ArticleDailyView.create!(article:, host: "ruby-news.dev", viewed_on: day, views: 120)
    ArticleDailyView.create!(article:, host: "ruby-news.jp", viewed_on: day - 1, views: 35)

    get madmin_root_path

    assert_response :success
    assert_select "#popular-articles a[href=?]", madmin_article_path(article)
    assert_select "#popular-articles span", text: "155"
    assert_select "#popular-articles", text: /#{(day - 6).iso8601} ~ #{day.iso8601}/
  end

  test "집계가 오래 멈춰 있어도 마지막 집계일 기준 7일 인기 기사를 표시한다" do
    article = articles(:ruby_article)
    stale_day = Date.current - 30
    ArticleDailyView.create!(article:, host: "ruby-news.dev", viewed_on: stale_day, views: 42)

    get madmin_root_path

    assert_response :success
    assert_select "#popular-articles a[href=?]", madmin_article_path(article)
    assert_select "#popular-articles span", text: "42"
    assert_select "#popular-articles", text: /#{(stale_day - 6).iso8601} ~ #{stale_day.iso8601}/
  end

  test "집계가 없으면 빈 상태를 표시한다" do
    get madmin_root_path

    assert_response :success
    assert_select "#popular-articles", text: /아직 집계된 조회수가 없습니다/
  end
end
