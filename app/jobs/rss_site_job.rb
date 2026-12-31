# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class RssSiteJob < ApplicationJob
  include RssHelper

  def self.enqueue_all
    RssSiteJob.perform_later(Site.kept.rss.order("id ASC").pluck(:id))
  end

  # Performs the job for a given site ID.
  #: (Array[Integer] | Integer ids) -> void
  def perform(ids)
    # ids는 Active Job의 arguments와 같은 객체라 shift로 바꾸면 재시도에서 현재 사이트가 빠진다.
    site_id, *ids = Array(ids)
    site = Site.kept.find_by(id: site_id)
    if site.nil?
      RssSiteJob.perform_later(ids) unless ids.empty?
      return
    end

    begin
      feed = fetch_feed(site)
      return unless feed # 다음 잡 예약은 ensure가 한다

      create_articles_from_feed(feed, site)

      site.update!(last_checked_at: Time.zone.now)
    rescue Faraday::ForbiddenError, Faraday::UnauthorizedError => e
      logger.warn("Site #{site.id} (#{site.name}) discarded: #{e.class} - #{e.message}")
      site.discard!
    rescue Faraday::TooManyRequestsError => e
      logger.warn("Site #{site.id} (#{site.name}) rate limited, skipping: #{e.message}")
    rescue StandardError => e
      logger.error("Site #{site.id} (#{site.name}) failed: #{e.class} - #{e.message}")
    ensure
      RssSiteJob.perform_later(ids) unless ids.empty?
    end
  end

  private

  def create_articles_from_feed(feed, site)
    new_articles = new_articles_from_feed(feed, site)
    unresolved = new_articles.reject do |article_attrs|
      create_article(with_original_url(article_attrs).merge(site: site))
      true
    rescue GoogleNews::Error => e
      logger.warn("Site #{site.id} (#{site.name}) Google News 원문 주소 확인 실패: #{e.message}")
      false
    end
    # 예외로 끝내 last_checked_at을 갱신하지 않으므로 다음 실행이 같은 항목을 다시 본다.
    raise GoogleNews::Error, "원문 주소를 얻지 못한 항목 #{unresolved.size}건" if unresolved.any?
  end

  #: (Hash[Symbol, untyped] attributes) -> Hash[Symbol, untyped]
  def with_original_url(attributes)
    return attributes unless GoogleNews.link?(attributes[:url])

    url = GoogleNews.original_url(attributes[:url])
    attributes.merge(url:, origin_url: url)
  end

  # Extracts new article attributes from the feed, ready for creation.
  def new_articles_from_feed(feed, site)
    attributes = feed_items(feed).map { |item| extract_item_attributes(item) }.compact

    if site.last_checked_at
      attributes.reject! { |attr| attr[:published_at] < site.last_checked_at }
    end
    return [] if attributes.empty?

    logger.debug attributes
    existing_urls = Article.where(origin_url: attributes.pluck(:origin_url)).pluck(:origin_url)
    # Google News 링크는 중간 주소라 여기서 거르지 않는다. 중복은 원문 주소를 얻은 뒤 create_article이 막는다.
    attributes.reject! { |attr| existing_urls.include?(attr[:origin_url]) && !GoogleNews.link?(attr[:url]) }
    attributes
  end
end
