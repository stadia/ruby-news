# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# GA4에서 받은 기사 상세 경로의 일별 조회수(screenPageViews). 호스트(.dev·.jp)마다 한 행이다.
class ArticleDailyView < ApplicationRecord
  WEEKLY_DAYS = 7

  belongs_to :article

  class << self
    # 기간 안의 두 호스트 조회수를 합쳐 삭제되지 않은(Article.kept) 기사만 많은 순(동률은 id)으로 고른다.
    #: (Range[Date] dates, ?limit: Integer) -> Array[[Article, Integer]]
    def top_articles(dates, limit: 10)
      totals = joins(:article).merge(Article.kept).where(viewed_on: dates)
                              .group(:article_id).order(Arel.sql("SUM(views) DESC"), :article_id)
                              .limit(limit).pluck(:article_id, Arel.sql("SUM(views)"))
      articles = Article.where(id: totals.map(&:first)).index_by(&:id)
      totals.map { |id, views| [ articles.fetch(id), views.to_i ] }
    end
  end
end
