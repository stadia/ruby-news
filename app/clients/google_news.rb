# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# Google News RSS의 링크는 원문이 아니라 중간 페이지를 가리키고 HTTP 리다이렉트도 하지 않는다.
# 중간 페이지에 실린 서명값을 Google 내부 주소로 보내 원문 주소를 얻는다.
# 비공개 주소라 예고 없이 바뀔 수 있으므로, 얻지 못하면 항상 Error로 알린다.
module GoogleNews
  class Error < StandardError; end

  HOST = "news.google.com"
  RESOLVE_URL = "https://news.google.com/_/DotsSplashUi/data/batchexecute"
  RPC_ID = "Fbv4je"
  # 내부 주소가 요구하는 고정 인자. 값의 뜻은 공개돼 있지 않다.
  RPC_CONTEXT = [
    [ "X", "X", [ "X", "X" ], nil, nil, 1, 1, "US:en", nil, 1, nil, nil, nil, nil, nil, 0, 1 ],
    "X", "X", 1, [ 1, 1, 1 ], 1, 1, nil, 0, 0, nil, 0
  ].freeze
  private_constant :RESOLVE_URL, :RPC_ID, :RPC_CONTEXT

  class << self
    #: (String url) -> bool
    def link?(url)
      URI.parse(url).host == HOST
    rescue URI::InvalidURIError
      false
    end

    #: (String link) -> String
    def original_url(link)
      page = SafeHttp.get_following_redirects(link).response
      node = Nokogiri::HTML5(page.body).at("[data-n-a-sg]")
      raise Error, "서명값이 없습니다 (HTTP #{page.status}): #{link}" if node.nil?

      response = Faraday.post(RESOLVE_URL, URI.encode_www_form("f.req" => rpc_request(node))) do |req|
        req.options.open_timeout = HttpTimeouts::OPEN
        req.options.timeout = HttpTimeouts::REQUEST
      end
      raise Error, "원문 주소 요청 실패 (HTTP #{response.status}): #{link}" unless response.success?

      parse_original_url(response.body)
    rescue Faraday::Error, SafeHttp::BlockedUrlError => e
      raise Error, "#{e.class}: #{e.message}"
    end

    private

    #: (untyped node) -> String
    def rpc_request(node)
      request = [ "garturlreq", RPC_CONTEXT, node["data-n-a-id"], node["data-n-a-ts"].to_i, node["data-n-a-sg"] ]
      JSON.generate([ [ [ RPC_ID, JSON.generate(request), nil, "generic" ] ] ])
    end

    # 응답은 JSON 앞에 `)]}'` 줄이 붙고, 결과는 그 안에 문자열로 한 번 더 감싸여 온다.
    #: (String body) -> String
    def parse_original_url(body)
      rows = JSON.parse(body.delete_prefix(")]}'"))
      row = rows.find { it.is_a?(Array) && it[1] == RPC_ID } if rows.is_a?(Array)
      result = JSON.parse(row&.at(2))
      url = result[1] if result.is_a?(Array)
      raise Error, "원문 주소가 아닙니다: #{url.inspect}" unless url.is_a?(String) && external_url?(url)

      url
    rescue JSON::ParserError, TypeError => e
      raise Error, "원문 주소 응답을 해석하지 못했습니다: #{e.class}"
    end

    #: (String url) -> bool
    def external_url?(url)
      uri = URI.parse(url)
      uri.is_a?(URI::HTTP) && uri.host.present? && uri.host != HOST
    rescue URI::InvalidURIError
      false
    end
  end
end
