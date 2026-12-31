# frozen_string_literal: true

require "test_helper"

class RssSiteJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  test "enqueue_all이 Site.kept.rss의 ID를 예약한다" do
    assert_enqueued_with(job: RssSiteJob, args: [ Site.kept.rss.order("id ASC").pluck(:id) ]) do
      RssSiteJob.enqueue_all
    end
  end

  test "RssSiteJob은 RssHelper를 포함한다" do
    assert_includes RssSiteJob.ancestors, RssHelper
  end

  test "DB 연결 오류로 재시도하면 처리하던 사이트 ID를 그대로 다시 예약한다" do
    raise_connection_error = ->(*) { raise ActiveRecord::ConnectionNotEstablished, "down" }

    Site.stub(:kept, raise_connection_error) do
      assert_enqueued_with(job: RssSiteJob, args: [ [ 1, 2 ] ]) do
        RssSiteJob.perform_now([ 1, 2 ])
      end
    end
  end

  test "피드를 받지 못한 사이트 뒤에는 다음 잡을 한 번만 예약한다" do
    site = Site.kept.rss.first
    job = RssSiteJob.new([ site.id, 2 ])
    job.define_singleton_method(:fetch_feed) { |_site| nil }

    assert_enqueued_jobs 1, only: RssSiteJob do
      job.perform_now
    end
  end

  test "Google News 링크는 원문 주소로 바꿔 등록하고 이미 있는 원문은 건너뛴다" do
    site = google_news_site
    existing = "https://example.com/existing"
    resolve = ->(link) { link.end_with?("OLD") ? existing : "https://example.com/new" }

    with_google_news_feed("OLD", "NEW") do
      Article.create!(url: existing, origin_url: existing, title: "Existing", user: User.first_bot)

      GoogleNews.stub(:original_url, resolve) do
        assert_difference "Article.count", 1 do
          RssSiteJob.perform_now([ site.id ])
        end
      end
    end

    assert_equal [ "https://example.com/new" ], site.articles.pluck(:origin_url)
    assert_operator site.reload.last_checked_at, :>, 1.minute.ago
  end

  test "원문 주소를 얻지 못한 항목이 있으면 나머지만 등록하고 다음 실행에서 다시 시도한다" do
    site = google_news_site
    checked_at = site.last_checked_at
    resolve = ->(link) { link.end_with?("BAD") ? raise(GoogleNews::Error, "changed") : "https://example.com/new" }

    with_google_news_feed("BAD", "NEW") do
      GoogleNews.stub(:original_url, resolve) do
        assert_enqueued_with(job: RssSiteJob, args: [ [ 2 ] ]) { RssSiteJob.perform_now([ site.id, 2 ]) }
      end
    end

    assert_equal [ "https://example.com/new" ], site.articles.pluck(:origin_url)
    assert_in_delta checked_at, site.reload.last_checked_at, 1
  end

  test "실패한 항목은 같은 사이트의 다음 수집에서 등록하고 확인 시각을 전진시킨다" do
    site = google_news_site
    checked_at = site.last_checked_at
    broken = true
    resolve = lambda do |link|
      raise GoogleNews::Error, "changed" if broken && link.end_with?("BAD")

      "https://example.com/#{link.split("/").last.downcase}"
    end

    with_google_news_feed("BAD", "NEW") do
      GoogleNews.stub(:original_url, resolve) do
        RssSiteJob.perform_now([ site.id ])
        broken = false

        assert_difference("Article.count", 1) { RssSiteJob.perform_now([ site.id ]) }
      end
    end

    assert_equal [ "https://example.com/bad", "https://example.com/new" ], site.articles.pluck(:origin_url).sort
    assert_operator site.reload.last_checked_at, :>, checked_at + 1.hour
  end

  test "중간 링크로 저장된 기사가 있어도 원문을 해석해 등록한다" do
    site = google_news_site
    link = "https://news.google.com/rss/articles/OLD"

    with_google_news_feed("OLD") do
      Article.create!(url: link, origin_url: link, title: "Intermediate", user: User.first_bot)

      GoogleNews.stub(:original_url, "https://example.com/original") { RssSiteJob.perform_now([ site.id ]) }
    end

    assert_equal [ "https://example.com/original" ], site.articles.pluck(:origin_url)
    assert Article.exists?(origin_url: link)
  end

  private

  def google_news_site
    User.first_bot.update_column(:username, "bot") # create_article이 찾는 등록자
    Site.create!(name: "Google News", client: :rss, url: "https://news.google.com/rss/search?q=rails", last_checked_at: 1.day.ago)
  end

  def with_google_news_feed(*ids, &)
    items = ids.map do |id|
      "<item><title>#{id}</title><link>https://news.google.com/rss/articles/#{id}</link><pubDate>#{1.hour.ago.rfc2822}</pubDate></item>"
    end
    feed = RSS::Parser.parse("<rss version=\"2.0\"><channel><title>t</title><link>https://news.google.com</link><description>d</description>#{items.join}</channel></rss>", false)
    page = Faraday::Response.new(status: 200, body: "<html><body>Body</body></html>", response_headers: {})

    RssClient.stub(:feed, feed) do
      SafeHttp.stub(:get_following_redirects, ->(url) { SafeHttp::Fetched.new(response: page, url:) }, &)
    end
  end
end
