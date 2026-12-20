# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# GA4 데이터는 확정까지 1~2일 걸리므로 매일 어제까지 사흘을 다시 받아 upsert한다.
class Ga4ArticleViewsJob < ApplicationJob
  queue_as :default

  retry_on Net::OpenTimeout, Net::ReadTimeout, wait: :polynomially_longer, attempts: 3

  DAYS = 3

  #: () -> void
  def perform
    credentials = ENV["GA4_CREDENTIALS_JSON"]
    if credentials.blank?
      raise Ga4ArticleViews::Error, "GA4_CREDENTIALS_JSON이 설정되지 않았습니다" if Rails.env.production?

      logger.warn("Ga4ArticleViewsJob skipped: GA4_CREDENTIALS_JSON이 없습니다")
      return
    end

    last = Date.current - 1
    dates = (last - (DAYS - 1))..last
    count = Ga4ArticleViews.sync(dates, token: Ga4ArticleViews.access_token(credentials))
    logger.info("Ga4ArticleViewsJob finished: dates=#{dates.begin}..#{dates.end}, rows=#{count}")
  end
end
