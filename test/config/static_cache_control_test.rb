# frozen_string_literal: true

require "test_helper"

# public_file_server.headers는 값을 문자열로 그대로 붙인다(Rack::Files). 예전에 lambda를 넣어
# 운영에서 `cache-control: #<Proc…>`이 나갔다. 해시가 붙은 파일의 immutable은 StaticCacheControl이 맡는다.
class StaticCacheControlTest < ActiveSupport::TestCase
  SHORT = "public, max-age=60"

  def call(path, status: 200)
    app = ->(_env) { [ status, { "cache-control" => SHORT }, [] ] }
    StaticCacheControl.new(app).call(Rack::MockRequest.env_for(path))[1]["cache-control"]
  end

  test "해시가 붙은 SPA 파일과 Rails assets는 1년 immutable이다" do
    %w[
      /spa-assets/app-f05679131b1ec5f3.css
      /spa-assets/news-spa-84b747a61d5d2861.js
      /spa-assets/news-spa-38180a8da85f0972_bg.wasm
      /assets/application-3f1a2b.css
    ].each do |path|
      assert_equal StaticCacheControl::IMMUTABLE, call(path), path
    end
  end

  test "해시가 없는 파일은 설정한 짧은 캐시를 그대로 둔다" do
    %w[/spa-assets/index.html /spa-assets/config.json /robots.txt /spa-assets/app.css].each do |path|
      assert_equal SHORT, call(path), path
    end
  end

  # 배포 중 다른 파드로 간 요청의 404를 CDN이 1년 붙잡으면 안 된다.
  test "404는 해시 경로여도 immutable로 바꾸지 않는다" do
    assert_equal SHORT, call("/spa-assets/app-f05679131b1ec5f3.css", status: 404)
  end

  test "정적 파일 서버보다 앞에 끼워 넣고, 설정 헤더 값은 모두 문자열이다" do
    middlewares = Rails.application.middleware.middlewares

    assert_operator middlewares.index(StaticCacheControl), :<, middlewares.index(ActionDispatch::Static)

    %w[development test production].each do |env|
      source = Rails.root.join("config/environments/#{env}.rb").read

      refute_match(/public_file_server\.headers\s*=\s*\{[^}]*lambda/m, source, env)
    end
  end
end
