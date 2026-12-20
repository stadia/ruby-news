# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# GA4 Data API에서 기사 상세 경로의 일별 조회수를 받아 ArticleDailyView에 upsert한다.
# 속성마다 10,000행 단위로 페이지네이션해 기간 전체의 날짜×경로를 받는다.
module Ga4ArticleViews
  Error = Class.new(StandardError)

  # 두 속성 모두 Asia/Seoul 시간대다.
  PROPERTIES = { "ruby-news.dev" => "497862440", "ruby-news.jp" => "542045013" }.freeze
  SCOPE = "https://www.googleapis.com/auth/analytics.readonly"
  PAGE_SIZE = 10_000
  OPEN_TIMEOUT = HttpTimeouts::OPEN
  READ_TIMEOUT = 30
  ERROR_DETAIL_LIMIT = 200
  ARTICLE_PATH = %r{\A/articles/([^/.]+)\z}

  class << self
    # 모든 속성을 받은 뒤에만 쓴다. 한 속성이라도 실패하면 기존 행을 그대로 둔다.
    #: (Range[Date] dates, token: String) -> Integer
    def sync(dates, token:)
      counts = PROPERTIES.keys.to_h { |host| [ host, article_counts(fetch(host, dates, token)) ] }
      ids = Article.kept.where(slug: counts.values.flat_map { |rows| rows.keys.map(&:first) }.uniq).pluck(:slug, :id).to_h
      now = Time.current
      rows = counts.flat_map do |host, by_slug|
        by_slug.filter_map do |(slug, viewed_on), views|
          next unless (article_id = ids[slug])

          { article_id:, host:, viewed_on:, views:, created_at: now, updated_at: now }
        end
      end
      ArticleDailyView.upsert_all(rows, unique_by: %i[article_id host viewed_on], update_only: %i[views]) if rows.any?
      rows.size
    end

    # 서비스 계정 키(JSON)로 서명한 JWT를 OAuth 액세스 토큰으로 바꾼다(RFC 7523).
    #: (String credentials_json) -> String
    def access_token(credentials_json)
      credentials = parse_credentials(credentials_json)
      token_uri = credentials.fetch("token_uri", "https://oauth2.googleapis.com/token")
      assertion = signed_jwt(credentials, token_uri)
      body = URI.encode_www_form(grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion:)
      response = post_http(URI(token_uri), body, "Content-Type" => "application/x-www-form-urlencoded")
      raise_http_error("GA4 토큰 발급 실패: HTTP #{response.code}", response) unless response.is_a?(Net::HTTPSuccess)

      JSON.parse(response.body.to_s).fetch("access_token")
    rescue JSON::ParserError, KeyError => e
      raise Error, "GA4 토큰 응답 해석 실패: #{e.class}"
    end

    private

    #: (String credentials_json) -> Hash[String, untyped]
    def parse_credentials(credentials_json)
      parsed = JSON.parse(credentials_json)
      raise Error, "GA4 서비스 계정 JSON 형식이 올바르지 않습니다" unless parsed.is_a?(Hash)

      parsed
    rescue JSON::ParserError
      raise Error, "GA4 서비스 계정 JSON 형식이 올바르지 않습니다"
    end

    #: (Hash[String, untyped] credentials, String token_uri) -> String
    def signed_jwt(credentials, token_uri)
      now = Time.now.to_i
      claims = { iss: credentials.fetch("client_email"), scope: SCOPE, aud: token_uri, iat: now, exp: now + 3600 }
      input = [ { alg: "RS256", typ: "JWT" }, claims ].map { |part| Base64.urlsafe_encode64(JSON.generate(part), padding: false) }.join(".")
      signature = OpenSSL::PKey::RSA.new(credentials.fetch("private_key")).sign("SHA256", input)
      "#{input}.#{Base64.urlsafe_encode64(signature, padding: false)}"
    rescue KeyError, OpenSSL::PKey::PKeyError => e
      raise Error, "GA4 서비스 계정 키 형식이 올바르지 않습니다: #{e.class}"
    end

    # [날짜(YYYYMMDD), 경로, 조회수] 행을 마지막 페이지까지 받는다.
    #: (String host, Range[Date] dates, String token) -> Array[[String, String, Integer]]
    def fetch(host, dates, token)
      uri = URI("https://analyticsdata.googleapis.com/v1beta/properties/#{PROPERTIES.fetch(host)}:runReport")
      headers = { "Authorization" => "Bearer #{token}", "Content-Type" => "application/json" }
      rows = [] #: Array[[String, String, Integer]]
      loop do
        response = post_http(uri, JSON.generate(query(host, dates, rows.size)), headers)
        raise_http_error("#{host} GA4 HTTP #{response.code}", response) unless response.is_a?(Net::HTTPSuccess)

        data = JSON.parse(response.body.to_s)
        page = data.fetch("rows", [])
        rows.concat(parse_report_rows(page))
        break if page.empty? || rows.size >= data.fetch("rowCount", 0)
      end
      rows
    rescue JSON::ParserError, KeyError, ArgumentError => e
      raise Error, "#{host} GA4 응답 해석 실패: #{e.class}"
    end

    #: (Array[Hash[String, untyped]] page) -> Array[[String, String, Integer]]
    def parse_report_rows(page)
      page.map do |row|
        date, path = row.fetch("dimensionValues").map { |value| value.fetch("value") }
        views = Integer(row.dig("metricValues", 0, "value"), 10)
        [ date, path, views ]
      end
    end

    #: (URI::Generic uri, String body, Hash[String, String] headers) -> Net::HTTPResponse
    def post_http(uri, body, headers)
      host = uri.host
      raise Error, "유효하지 않은 URI입니다" if host.nil?

      Net::HTTP.start(host, uri.port, use_ssl: uri.scheme == "https", open_timeout: OPEN_TIMEOUT, read_timeout: READ_TIMEOUT) do |http|
        request = Net::HTTP::Post.new(uri, headers)
        request.body = body
        http.request(request)
      end
    end

    #: (String prefix, Net::HTTPResponse response) -> bot
    def raise_http_error(prefix, response)
      detail = error_detail(response)
      raise Error, detail ? "#{prefix} (#{detail})" : prefix
    end

    #: (Net::HTTPResponse response) -> String?
    def error_detail(response)
      body = response.body.to_s.strip
      return if body.empty?

      parsed = begin
        JSON.parse(body)
      rescue JSON::ParserError
        return body.truncate(ERROR_DETAIL_LIMIT)
      end
      detail = parsed.dig("error", "message") if parsed.is_a?(Hash) && parsed["error"].is_a?(Hash)
      detail ||= parsed["error_description"] || parsed["error"] if parsed.is_a?(Hash)
      detail.to_s.strip.presence&.truncate(ERROR_DETAIL_LIMIT)
    end

    # 같은 기사로 풀리는 경로(끝 슬래시, 퍼센트 인코딩)를 [slug, 날짜]마다 합친다.
    # 깨진 UTF-8·NUL 바이트가 섞인 경로는 한 행만 건너뛰어 전체 집계가 중단되지 않게 한다.
    #: (Array[[String, String, Integer]] rows) -> Hash[[String, Date], Integer]
    def article_counts(rows)
      rows.each_with_object(Hash.new(0)) do |(date, path, views), counts|
        decoded = URI::DEFAULT_PARSER.unescape(path)
        next if !decoded.valid_encoding? || decoded.include?("\0")

        slug = decoded.delete_suffix("/")[ARTICLE_PATH, 1]
        next if slug.nil? || slug == "new" || !views.positive?

        counts[[ slug, Date.strptime(date, "%Y%m%d") ]] += views
      end
    rescue Date::Error => e
      raise Error, "GA4 날짜 형식 해석 실패: #{e.message}"
    end

    #: (String host, Range[Date] dates, Integer offset) -> Hash[Symbol, untyped]
    def query(host, dates, offset)
      {
        dateRanges: [ { startDate: dates.begin.iso8601, endDate: dates.end.iso8601 } ],
        dimensions: [ { name: "date" }, { name: "pagePath" } ],
        metrics: [ { name: "screenPageViews" } ],
        dimensionFilter: { andGroup: { expressions: [
          { filter: { fieldName: "hostName", stringFilter: { matchType: "EXACT", value: host } } },
          { filter: { fieldName: "pagePath", stringFilter: { matchType: "BEGINS_WITH", value: "/articles/" } } }
        ] } },
        orderBys: [ { dimension: { dimensionName: "date" } }, { dimension: { dimensionName: "pagePath" } } ],
        offset: offset.to_s, limit: PAGE_SIZE.to_s
      }
    end
  end
end
