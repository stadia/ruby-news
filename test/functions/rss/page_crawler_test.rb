# frozen_string_literal: true

require "test_helper"

module Rss
  class PageCrawlerTest < ActiveSupport::TestCase
    setup do
      @site = sites(:hacker_news_ruby)
    end

    test "feed가 nil이면 Article을 생성하지 않는다" do
      Rss::PageCrawler.stub(:fetch_feed, nil) do
        assert_no_difference("Article.count") do
          Rss::PageCrawler.crawl(@site)
        end
      end
    end

    test "feed_items가 비어 있으면 PageLinksClient.fetch를 호출하지 않는다" do
      assert_empty fetched_urls_for([])
    end

    test "site.last_checked_at 이전 published_at은 필터링되어 PageLinksClient.fetch를 호출하지 않는다" do
      @site.last_checked_at = 1.day.ago

      assert_empty fetched_urls_for([ { url: "https://example.com/old", published_at: 10.days.ago, origin_url: "https://example.com/old" } ])
    end

    test "pdf URL은 PageLinksClient.fetch를 호출하지 않는다" do
      assert_empty fetched_urls_for([ { url: "https://example.com/file.pdf", published_at: Time.zone.now, origin_url: "https://example.com/file.pdf" } ])
    end

    test "url이 비어 있으면 PageLinksClient.fetch를 호출하지 않는다" do
      assert_empty fetched_urls_for([ { url: nil, published_at: Time.zone.now, origin_url: "https://example.com/list" } ])
    end

    test "published_at이 nil이어도 필터링 중 예외가 나지 않는다" do
      @site.last_checked_at = Time.zone.now
      undated_attr = { url: "https://example.com/list", published_at: nil, origin_url: "https://example.com/list" }
      fetched = false

      Rss::PageCrawler.stub(:fetch_feed, Object.new) do
        Rss::PageCrawler.stub(:feed_items, [ :item ]) do
          Rss::PageCrawler.stub(:extract_item_attributes, undated_attr) do
            PageLinksClient.stub(:fetch, ->(*) { fetched = true; [] }) do
              assert_no_difference("Article.count") do
                Rss::PageCrawler.crawl(@site)
              end
            end
          end
        end
      end

      assert fetched, "published_at이 nil이어도 링크 수집 단계까지 진행되어야 합니다"
    end

    test "한 페이지의 링크 수집이 실패해도 다음 페이지의 링크를 처리한다" do
      failing, working = %w[https://example.com/failing https://example.com/working].map do |url|
        { url:, published_at: Time.zone.now, origin_url: url }
      end
      fetch = lambda do |url|
        raise Faraday::ConnectionFailed, "timeout" if url == failing[:url]

        [ "https://example.org/new-article" ]
      end
      created = []

      Articles::Utils.stub(:should_ignore_url?, false) do
        Rss::PageCrawler.stub(:create_article, ->(**attrs) { created << attrs[:url] }) do
          crawl_items([ failing, working ], fetch:)
        end
      end

      assert_equal [ "https://example.org/new-article" ], created
    end

    test "이미 존재하는 origin_url은 Article을 새로 만들지 않는다" do
      existing = articles(:ruby_article).origin_url
      list_attr = { url: "https://example.com/list", published_at: Time.zone.now, origin_url: "https://example.com/list" }

      Articles::Utils.stub(:should_ignore_url?, false) do
        Rss::PageCrawler.stub(:fetch_feed, Object.new) do
          Rss::PageCrawler.stub(:feed_items, [ :item ]) do
            Rss::PageCrawler.stub(:extract_item_attributes, list_attr) do
              PageLinksClient.stub(:fetch, [ existing ]) do
                assert_no_difference("Article.count") do
                  Rss::PageCrawler.crawl(@site)
                end
              end
            end
          end
        end
      end
    end

    private

    def crawl_items(items, fetch:)
      Rss::PageCrawler.stub(:fetch_feed, Object.new) do
        Rss::PageCrawler.stub(:feed_items, items) do
          Rss::PageCrawler.stub(:extract_item_attributes, ->(item) { item }) do
            PageLinksClient.stub(:fetch, fetch) { Rss::PageCrawler.crawl(@site) }
          end
        end
      end
    end

    # 크롤러가 fetch의 예외를 삼키므로, 예외를 던지는 대역 대신 호출된 URL을 기록해 crawl이 끝난 뒤 확인한다.
    def fetched_urls_for(items)
      [].tap { |urls| crawl_items(items, fetch: ->(url) { urls << url; [] }) }
    end
  end
end
