# frozen_string_literal: true

require "date"
require "json"
require "net/http"

# 두 속성 모두 UTC+9. 오늘을 제외한 7일을 같은 날짜로 고정한다.
module Ga4TopArticles
  PROPERTIES = { "ruby-news.dev" => "497862440", "ruby-news.jp" => "542045013" }.freeze

  class << self
    def main
      token = ENV["GA4_ACCESS_TOKEN"]
      abort "GA4_ACCESS_TOKEN이 필요합니다." if token.to_s.empty?

      last = ARGV.empty? ? Time.now.getlocal("+09:00").to_date - 1 : Date.iso8601(ARGV.fetch(0))
      dev, jp = PROPERTIES.keys.map { |host| views(host, last, token) }
      warn "#{last - 6} ~ #{last} (UTC+9)  ruby-news.dev #{dev.values.sum}  ruby-news.jp #{jp.values.sum}"
      puts %w[rank total dev jp path].join("\t")
      ranking(dev, jp).each_with_index do |(path, total), index|
        puts [ index + 1, total, dev.fetch(path, 0), jp.fetch(path, 0), path ].join("\t")
      end
    end

    def views(host, last, token)
      uri = URI("https://analyticsdata.googleapis.com/v1beta/properties/#{PROPERTIES.fetch(host)}:runReport")
      headers = { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" }
      pages = {}
      loop do
        response = Net::HTTP.post(uri, JSON.generate(query(host, last, pages.size)), headers)
        raise "#{host} GA4 HTTP #{response.code}" unless response.is_a?(Net::HTTPSuccess)

        data = JSON.parse(response.body)
        before = pages.size
        data.fetch("rows", []).each do |row|
          path = row.fetch("dimensionValues").first.fetch("value")
          pages[path] = Integer(row.fetch("metricValues").first.fetch("value"), 10)
        end
        break if pages.size >= data.fetch("rowCount", 0)
        raise "#{host} GA4 페이지 누락" if before == pages.size
      end
      articles(pages)
    end

    def ranking(dev, jp)
      combined = dev.merge(jp) { |_, a, b| a + b }
      combined.sort_by { |path, count| [ -count, path ] }.first(10).to_h
    end

    def articles(pages)
      counts = Hash.new(0)
      pages.each do |path, count|
        path = URI::DEFAULT_PARSER.unescape(path).delete_suffix("/")
        next unless path.match?(%r{\A/articles/[^/.]+\z}) && path != "/articles/new" && count.positive?

        counts[path] += count
      end
      counts
    end

    private

    def query(host, last, offset)
      {
        dateRanges: [ { startDate: (last - 6).iso8601, endDate: last.iso8601 } ],
        dimensions: [ { name: "pagePath" } ],
        metrics: [ { name: "screenPageViews" } ],
        dimensionFilter: { filter: { fieldName: "hostName", stringFilter: { matchType: "EXACT", value: host } } },
        orderBys: [ { dimension: { dimensionName: "pagePath" } } ],
        offset: offset.to_s, limit: "10000"
      }
    end
  end
end

Ga4TopArticles.main if $PROGRAM_NAME == __FILE__
