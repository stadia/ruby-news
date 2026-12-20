# frozen_string_literal: true

require "test_helper"

class ArticleDailyViewTest < ActiveSupport::TestCase
  test "기간 안의 두 호스트 조회수를 합쳐 공개 기사만 많은 순으로 고른다" do
    ruby, rails, perf = articles(:ruby_article, :korean_content_article, :site_only_article)
    deleted = articles(:deleted_article)
    day = Date.new(2026, 12, 19)
    [
      [ ruby, "ruby-news.dev", day, 2 ], [ ruby, "ruby-news.jp", day - 1, 3 ],
      [ rails, "ruby-news.dev", day, 6 ], [ perf, "ruby-news.dev", day, 6 ],
      [ deleted, "ruby-news.dev", day, 100 ], [ ruby, "ruby-news.dev", day - 7, 100 ]
    ].each { |article, host, viewed_on, views| ArticleDailyView.create!(article:, host:, viewed_on:, views:) }

    top = ArticleDailyView.top_articles(day - 6..day, limit: 2)

    assert_equal [ [ rails.id, 6 ], [ perf.id, 6 ] ].sort_by(&:first), top.map { |article, views| [ article.id, views ] }
    assert_equal 3, ArticleDailyView.top_articles(day - 6..day).size
    assert_equal 5, ArticleDailyView.top_articles(day - 6..day).to_h.transform_keys(&:id).fetch(ruby.id)
  end

  test "기사가 delete_all로 삭제되면 조회수 행도 FK cascade로 함께 삭제된다" do
    article = Article.create!(url: "https://example.com/cascade-test", slug: "cascade-test", title: "Cascade", user: users(:admin))
    ArticleDailyView.create!(article:, host: "ruby-news.dev", viewed_on: Date.new(2026, 12, 19), views: 5)

    assert_difference -> { ArticleDailyView.where(article_id: article.id).count }, -1 do
      Article.where(id: article.id).delete_all
    end
  end
end
