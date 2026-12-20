# frozen_string_literal: true

require "test_helper"

class Ga4ArticleViewsTest < ActiveSupport::TestCase
  DATES = Date.new(2026, 12, 17)..Date.new(2026, 12, 19)

  def report(rows, row_count: rows.size)
    response = Net::HTTPOK.new("1.1", "200", "OK")
    body = JSON.generate(rowCount: row_count, rows: rows.map do |date, path, views|
      { dimensionValues: [ { value: date }, { value: path } ], metricValues: [ { value: views.to_s } ] }
    end)
    response.define_singleton_method(:body) { body }
    response
  end

  def stub_http_post(handler)
    http = Object.new
    http.define_singleton_method(:request) do |req|
      uri = URI::HTTPS.build(host: @host, port: @port, path: req.path)
      handler.call(uri, req.body, req.to_hash.transform_values(&:first))
    end
    Net::HTTP.stub(:start, ->(host, port, **opts, &block) {
      assert_equal Ga4ArticleViews::OPEN_TIMEOUT, opts[:open_timeout]
      assert_equal Ga4ArticleViews::READ_TIMEOUT, opts[:read_timeout]
      http.instance_variable_set(:@host, host)
      http.instance_variable_set(:@port, port)
      block.call(http)
    }) { yield }
  end

  def error_response(klass, code, message, body = "")
    response = klass.new("1.1", code, message)
    response.define_singleton_method(:body) { body }
    response
  end

  test "기사 상세 경로만 기사별·호스트별·일별로 합산해 쌓는다" do
    ruby = articles(:ruby_article)
    rails = articles(:korean_content_article)
    deleted = articles(:deleted_article)
    encoded_slug = ruby.slug.sub("-", "%2D")
    responses = {
      "497862440" => report([
        [ "20261219", "/articles/#{ruby.slug}", 5 ],
        [ "20261219", "/articles/#{ruby.slug}/", 2 ],
        [ "20261219", "/articles/#{encoded_slug}", 1 ],
        [ "20261219", "/articles/%FF", 99 ],
        [ "20261219", "/articles/foo%00bar", 99 ],
        [ "20261219", "/articles/#{deleted.slug}", 99 ],
        [ "20261219", "/articles/new", 99 ],
        [ "20261219", "/articles", 99 ],
        [ "20261219", "/articles/#{ruby.slug}.md", 99 ],
        [ "20261219", "/articles/unknown-slug", 99 ],
        [ "20261218", "/articles/#{rails.slug}", 3 ]
      ]),
      "542045013" => report([ [ "20261219", "/articles/#{ruby.slug}", 4 ] ])
    }
    post = ->(uri, _body, _headers) { responses.fetch(uri.to_s[%r{properties/(\d+):}, 1]) }

    stub_http_post(post) { assert_equal 3, Ga4ArticleViews.sync(DATES, token: "t") }

    rows = ArticleDailyView.order(:host, :viewed_on).pluck(:article_id, :host, :viewed_on, :views)

    assert_equal [
      [ rails.id, "ruby-news.dev", Date.new(2026, 12, 18), 3 ],
      [ ruby.id, "ruby-news.dev", Date.new(2026, 12, 19), 8 ],
      [ ruby.id, "ruby-news.jp", Date.new(2026, 12, 19), 4 ]
    ], rows
  end

  test "다시 집계하면 같은 날의 조회수를 덮어쓴다" do
    ruby = articles(:ruby_article)
    ArticleDailyView.create!(article: ruby, host: "ruby-news.dev", viewed_on: Date.new(2026, 12, 19), views: 1)
    post = ->(uri, _body, _headers) { uri.to_s.include?("497862440") ? report([ [ "20261219", "/articles/#{ruby.slug}", 8 ] ]) : report([]) }

    stub_http_post(post) { Ga4ArticleViews.sync(DATES, token: "t") }

    assert_equal [ 8 ], ArticleDailyView.where(article: ruby).pluck(:views)
  end

  test "속성의 운영 호스트만 걸러 마지막 페이지까지 조회한다" do
    offsets = []
    post = lambda do |uri, body, headers|
      assert_equal "Bearer t", headers.fetch("authorization")
      query = JSON.parse(body)

      assert_equal [ { "startDate" => "2026-12-17", "endDate" => "2026-12-19" } ], query.fetch("dateRanges")
      assert_equal %w[date pagePath], query.fetch("dimensions").pluck("name")
      host = uri.to_s.include?("497862440") ? "ruby-news.dev" : "ruby-news.jp"

      assert_includes query.dig("dimensionFilter", "andGroup", "expressions").pluck("filter"),
                      { "fieldName" => "hostName", "stringFilter" => { "matchType" => "EXACT", "value" => host } }
      offsets << [ host, query.fetch("offset") ]
      report([ [ "20261219", "/articles/p#{offsets.size}", 1 ] ], row_count: host == "ruby-news.dev" ? 2 : 1)
    end

    stub_http_post(post) { Ga4ArticleViews.sync(DATES, token: "t") }

    assert_equal [ [ "ruby-news.dev", "0" ], [ "ruby-news.dev", "1" ], [ "ruby-news.jp", "0" ] ], offsets
  end

  test "한 속성이라도 실패하면 기존 행을 그대로 두고 오류 상세를 담아 실패한다" do
    ruby = articles(:ruby_article)
    ArticleDailyView.create!(article: ruby, host: "ruby-news.dev", viewed_on: Date.new(2026, 12, 19), views: 3)
    forbidden = error_response(
      Net::HTTPForbidden, "403", "Forbidden",
      JSON.generate(error: { code: 403, message: "User does not have sufficient permissions for this property." })
    )
    post = lambda do |uri, _body, _headers|
      uri.to_s.include?("497862440") ? report([ [ "20261219", "/articles/#{ruby.slug}", 8 ] ]) : forbidden
    end

    stub_http_post(post) do
      error = assert_raises(Ga4ArticleViews::Error) { Ga4ArticleViews.sync(DATES, token: "t") }
      assert_match(/ruby-news\.jp.*403.*sufficient permissions/, error.message)
    end
    assert_equal [ 3 ], ArticleDailyView.where(article: ruby).pluck(:views)
  end

  test "서비스 계정 키로 서명한 JWT를 액세스 토큰으로 바꾼다" do
    key = OpenSSL::PKey::RSA.new(2048)
    credentials = JSON.generate(client_email: "sa@example.iam.gserviceaccount.com", private_key: key.to_pem, token_uri: "https://oauth2.example/token")
    post = lambda do |uri, body, _headers|
      assert_equal "https://oauth2.example/token", uri.to_s
      form = URI.decode_www_form(body).to_h

      assert_equal "urn:ietf:params:oauth:grant-type:jwt-bearer", form.fetch("grant_type")
      header, payload, signature = form.fetch("assertion").split(".")

      assert key.public_key.verify("SHA256", Base64.urlsafe_decode64(signature), "#{header}.#{payload}")
      claims = JSON.parse(Base64.urlsafe_decode64(payload))

      assert_equal [ "sa@example.iam.gserviceaccount.com", Ga4ArticleViews::SCOPE, "https://oauth2.example/token" ], claims.values_at("iss", "scope", "aud")

      response = Net::HTTPOK.new("1.1", "200", "OK")
      response.define_singleton_method(:body) { JSON.generate(access_token: "ya29.token") }
      response
    end

    stub_http_post(post) { assert_equal "ya29.token", Ga4ArticleViews.access_token(credentials) }
  end

  test "토큰 발급 HTTP 실패 시 상태 코드와 오류 설명을 담아 실패한다" do
    key = OpenSSL::PKey::RSA.new(2048)
    credentials = JSON.generate(client_email: "sa@example.iam.gserviceaccount.com", private_key: key.to_pem, token_uri: "https://oauth2.example/token")
    bad_request = error_response(
      Net::HTTPBadRequest, "400", "Bad Request",
      JSON.generate(error: "invalid_grant", error_description: "Invalid JWT Signature.")
    )

    stub_http_post(->(*_) { bad_request }) do
      error = assert_raises(Ga4ArticleViews::Error) { Ga4ArticleViews.access_token(credentials) }
      assert_match(/400.*Invalid JWT Signature/, error.message)
    end
  end

  test "서비스 계정 JSON 파싱 실패 시 원문 키 내용을 노출하지 않고 Error를 낸다" do
    broken = '{"private_key": "SECRET_KEY_MATERIAL", broken'
    error = assert_raises(Ga4ArticleViews::Error) { Ga4ArticleViews.access_token(broken) }

    refute_includes error.message, "SECRET_KEY_MATERIAL"
  end
end
