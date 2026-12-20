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

  test "기사 상세 경로만 기사별·호스트별·일별로 합산해 쌓는다" do
    ruby = articles(:ruby_article)
    rails = articles(:korean_content_article)
    responses = {
      "497862440" => report([
        [ "20261219", "/articles/#{ruby.slug}", 5 ],
        [ "20261219", "/articles/#{ruby.slug}/", 2 ],
        [ "20261219", "/articles/new", 99 ],
        [ "20261219", "/articles", 99 ],
        [ "20261219", "/articles/#{ruby.slug}.md", 99 ],
        [ "20261219", "/articles/unknown-slug", 99 ],
        [ "20261218", "/articles/#{rails.slug}", 3 ]
      ]),
      "542045013" => report([ [ "20261219", "/articles/#{ruby.slug}", 4 ] ])
    }
    post = ->(uri, _body, _headers) { responses.fetch(uri.to_s[%r{properties/(\d+):}, 1]) }

    Net::HTTP.stub(:post, post) { assert_equal 3, Ga4ArticleViews.sync(DATES, token: "t") }

    rows = ArticleDailyView.order(:host, :viewed_on).pluck(:article_id, :host, :viewed_on, :views)

    assert_equal [
      [ rails.id, "ruby-news.dev", Date.new(2026, 12, 18), 3 ],
      [ ruby.id, "ruby-news.dev", Date.new(2026, 12, 19), 7 ],
      [ ruby.id, "ruby-news.jp", Date.new(2026, 12, 19), 4 ]
    ], rows
  end

  test "다시 집계하면 같은 날의 조회수를 덮어쓴다" do
    ruby = articles(:ruby_article)
    ArticleDailyView.create!(article: ruby, host: "ruby-news.dev", viewed_on: Date.new(2026, 12, 19), views: 1)
    post = ->(uri, _body, _headers) { uri.to_s.include?("497862440") ? report([ [ "20261219", "/articles/#{ruby.slug}", 8 ] ]) : report([]) }

    Net::HTTP.stub(:post, post) { Ga4ArticleViews.sync(DATES, token: "t") }

    assert_equal [ 8 ], ArticleDailyView.where(article: ruby).pluck(:views)
  end

  test "속성의 운영 호스트만 걸러 마지막 페이지까지 조회한다" do
    offsets = []
    post = lambda do |uri, body, headers|
      assert_equal "Bearer t", headers.fetch("Authorization")
      query = JSON.parse(body)

      assert_equal [ { "startDate" => "2026-12-17", "endDate" => "2026-12-19" } ], query.fetch("dateRanges")
      assert_equal %w[date pagePath], query.fetch("dimensions").pluck("name")
      host = uri.to_s.include?("497862440") ? "ruby-news.dev" : "ruby-news.jp"

      assert_includes query.dig("dimensionFilter", "andGroup", "expressions").pluck("filter"),
                      { "fieldName" => "hostName", "stringFilter" => { "matchType" => "EXACT", "value" => host } }
      offsets << [ host, query.fetch("offset") ]
      report([ [ "20261219", "/articles/p#{offsets.size}", 1 ] ], row_count: host == "ruby-news.dev" ? 2 : 1)
    end

    Net::HTTP.stub(:post, post) { Ga4ArticleViews.sync(DATES, token: "t") }

    assert_equal [ [ "ruby-news.dev", "0" ], [ "ruby-news.dev", "1" ], [ "ruby-news.jp", "0" ] ], offsets
  end

  test "한 속성이라도 실패하면 아무것도 쓰지 않고 오류를 낸다" do
    ruby = articles(:ruby_article)
    post = lambda do |uri, _body, _headers|
      uri.to_s.include?("497862440") ? report([ [ "20261219", "/articles/#{ruby.slug}", 8 ] ]) : Net::HTTPForbidden.new("1.1", "403", "Forbidden")
    end

    Net::HTTP.stub(:post, post) do
      error = assert_raises(Ga4ArticleViews::Error) { Ga4ArticleViews.sync(DATES, token: "t") }
      assert_match(/ruby-news\.jp.*403/, error.message)
    end
    assert_equal 0, ArticleDailyView.count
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

    Net::HTTP.stub(:post, post) { assert_equal "ya29.token", Ga4ArticleViews.access_token(credentials) }
  end
end
