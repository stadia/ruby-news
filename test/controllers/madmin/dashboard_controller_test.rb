# frozen_string_literal: true

require "test_helper"

class Madmin::DashboardControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in_as users(:admin) }

  test "새 주가 시작되면 지난주 조회수를 빼고 월요일부터 다시 합산한다" do
    article = articles(:ruby_article)
    tuesday = Date.new(2026, 12, 29)
    ArticleDailyView.create!(article:, host: "ruby-news.dev", viewed_on: tuesday, views: 120)
    ArticleDailyView.create!(article:, host: "ruby-news.jp", viewed_on: tuesday - 1, views: 35)
    ArticleDailyView.create!(article:, host: "ruby-news.dev", viewed_on: tuesday - 2, views: 1000)

    get madmin_root_path

    assert_response :success
    assert_select "#popular-articles a[href=?]", madmin_article_path(article)
    assert_select "#popular-articles span", text: "155"
    assert_select "#popular-articles", text: /2026-12-28 ~ 2026-12-29/
  end

  test "월요일 집계가 저장되면 지난주 전체에서 월요일 하루로 바뀐다" do
    article = articles(:ruby_article)
    monday = Date.new(2026, 12, 28)
    ArticleDailyView.create!(article:, host: "ruby-news.dev", viewed_on: monday - 7, views: 30)
    ArticleDailyView.create!(article:, host: "ruby-news.dev", viewed_on: monday - 1, views: 12)

    get madmin_root_path

    assert_select "#popular-articles span", text: "42"
    assert_select "#popular-articles", text: /2026-12-21 ~ 2026-12-27/

    ArticleDailyView.create!(article:, host: "ruby-news.dev", viewed_on: monday, views: 7)

    get madmin_root_path

    assert_select "#popular-articles span", text: "7"
    assert_select "#popular-articles", text: /2026-12-28 ~ 2026-12-28/
  end

  test "집계가 오래 멈춰 있어도 마지막 집계일이 속한 주의 인기 기사를 표시한다" do
    article = articles(:ruby_article)
    stale_day = Date.new(2026, 11, 29) # 일요일: 한 주 전체가 보인다
    ArticleDailyView.create!(article:, host: "ruby-news.dev", viewed_on: stale_day, views: 42)

    get madmin_root_path

    assert_response :success
    assert_select "#popular-articles a[href=?]", madmin_article_path(article)
    assert_select "#popular-articles span", text: "42"
    assert_select "#popular-articles", text: /2026-11-23 ~ 2026-11-29/
  end

  test "집계가 없으면 빈 상태를 표시한다" do
    get madmin_root_path

    assert_response :success
    assert_select "#popular-articles", text: /아직 집계된 조회수가 없습니다/
  end
end
