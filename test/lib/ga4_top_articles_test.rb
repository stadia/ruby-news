# frozen_string_literal: true

require "test_helper"
require_relative "../../script/ga4_top_articles"

class Ga4TopArticlesTest < ActiveSupport::TestCase
  test "두 호스트의 같은 slug를 합친 다음 동률은 경로 순으로 10개를 고른다" do
    dev = (1..12).to_h { |i| [ "/articles/a#{i}", 5 ] }
    dev.merge!("/articles" => 99, "/articles/new" => 99, "/articles/news.md" => 99,
               "/articles/a/b" => 99, "/posts/a" => 99, "/articles/%EB%A3%A8/" => 3)
    jp = { "/articles/루" => 4, "/articles/a9" => 3 }

    top = Ga4TopArticles.ranking(Ga4TopArticles.articles(dev), Ga4TopArticles.articles(jp))

    assert_equal 10, top.size
    assert_equal [ "/articles/a9", "/articles/루", "/articles/a1", "/articles/a10" ], top.keys.first(4)
    assert_equal [ 8, 7, 5, 5 ], top.values.first(4)
  end

  test "속성별 운영 호스트만 필터링하고 마지막 페이지까지 조회한다" do
    offsets = []
    post = lambda do |uri, body, headers|
      assert_equal "https://analyticsdata.googleapis.com/v1beta/properties/497862440:runReport", uri.to_s
      assert_equal "Bearer test", headers.fetch("Authorization")
      query = JSON.parse(body)

      assert_equal [ { "startDate" => "2026-12-13", "endDate" => "2026-12-19" } ], query.fetch("dateRanges")
      assert_equal [ { "name" => "screenPageViews" } ], query.fetch("metrics")
      assert_equal [ { "name" => "pagePath" } ], query.fetch("dimensions")
      filter = query.dig("dimensionFilter", "filter")

      assert_equal "hostName", filter.fetch("fieldName")
      assert_equal "EXACT", filter.dig("stringFilter", "matchType")
      assert_equal "ruby-news.dev", filter.dig("stringFilter", "value")
      offsets << query.fetch("offset")
      row = { dimensionValues: [ { value: "/articles/a#{offsets.size}" } ], metricValues: [ { value: "4" } ] }
      response = Net::HTTPOK.new("1.1", "200", "OK")
      response.define_singleton_method(:body) { JSON.generate(rowCount: 2, rows: [ row ]) }
      response
    end

    Net::HTTP.stub(:post, post) do
      result = Ga4TopArticles.views("ruby-news.dev", Date.new(2026, 12, 19), "test")

      assert_equal({ "/articles/a1" => 4, "/articles/a2" => 4 }, result)
      assert_equal %w[0 1], offsets
    end
  end

  test "조회 오류는 0건으로 간주하지 않는다" do
    Net::HTTP.stub(:post, Net::HTTPForbidden.new("1.1", "403", "Forbidden")) do
      error = assert_raises(RuntimeError) { Ga4TopArticles.views("ruby-news.jp", Date.today, "test") }
      assert_match(/403/, error.message)
    end
  end
end
