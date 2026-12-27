# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 외부 HTML 페이지를 가져와 `<a href>` 링크 목록을 추출한다(Infrastructure).
# 도메인 필터링·로깅·오류 격리 정책은 호출자(`Rss::PageCrawler`)가 소유하며,
# 네트워크·파싱 예외는 삼키지 않고 호출자에게 그대로 전파한다.
module PageLinksClient
  class << self
    # 2xx 응답의 HTML에서 비어 있지 않은 `a[href]` 문자열을 추출한다.
    # 2xx 이외의 응답은 빈 배열을 반환한다.
    #: (String url) -> Array[String]
    def fetch(url)
      response = Faraday.get(url) do |req|
        req.options.open_timeout = HttpTimeouts::OPEN
        req.options.timeout = HttpTimeouts::REQUEST
      end
      return [] unless response.status.to_i.between?(200, 299)

      Nokogiri::HTML5(response.body).css("a[href]").filter_map do |a|
        href = a["href"]
        href if href.is_a?(String) && href.present?
      end
    end
  end
end
