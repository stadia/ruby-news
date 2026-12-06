# frozen_string_literal: true

require "test_helper"
require "tmpdir"

# public_file_server.headers는 값을 문자열로 그대로 붙인다(Rack::Files). 예전에 lambda를 넣어
# 운영에서 `cache-control: #<Proc…>`이 나갔다. 해시가 붙은 파일의 immutable은 StaticCacheControl이 맡는다.
class StaticCacheControlTest < ActiveSupport::TestCase
  def call(path, status: 200)
    app = ->(_env) { [ status, { "cache-control" => StaticCacheControl::SHORT }, [] ] }
    StaticCacheControl.new(app).call(Rack::MockRequest.env_for(path))[1]["cache-control"]
  end

  def with_static_stack
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "spa-assets"))
      File.write(File.join(dir, "spa-assets", "app-f05679131b1ec5f3.css"), "body { color: black; }")
      File.write(File.join(dir, "spa-assets", "config.json"), "{}")

      fallback = ->(_env) { [ 404, {}, [ "Not Found" ] ] }
      static = ActionDispatch::Static.new(fallback, dir, headers: { "cache-control" => StaticCacheControl::SHORT })
      yield Rack::MockRequest.new(StaticCacheControl.new(static))
    end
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

  test "해시가 없거나 형식이 맞지 않는 파일은 설정한 짧은 캐시를 그대로 둔다" do
    %w[
      /spa-assets/index.html
      /spa-assets/config.json
      /robots.txt
      /spa-assets/app.css
      /spa-assets/app-f05679131b1ec5f3.css.map
      /spa-assets/app-f05679131b1ec5f.css
      /spa-assets/app-f05679131b1ec5f30.css
      /spa-assets/app-F05679131B1EC5F3.css
    ].each do |path|
      assert_equal StaticCacheControl::SHORT, call(path), path
    end
  end

  # 배포 중 다른 파드로 간 요청의 404를 CDN이 1년 붙잡으면 안 된다.
  test "404는 해시 경로여도 immutable로 바꾸지 않는다" do
    assert_equal StaticCacheControl::SHORT, call("/spa-assets/app-f05679131b1ec5f3.css", status: 404)
  end

  test "실제 ActionDispatch::Static을 거친 200·206·304 해시 파일 응답은 1년 immutable이고 중복 헤더가 없다" do
    with_static_stack do |request|
      res_200 = request.get("/spa-assets/app-f05679131b1ec5f3.css")

      assert_equal 200, res_200.status
      assert_equal StaticCacheControl::IMMUTABLE, res_200.headers["cache-control"]
      assert_equal 1, res_200.headers.keys.count { |k| k.casecmp?("cache-control") }

      res_206 = request.get("/spa-assets/app-f05679131b1ec5f3.css", "HTTP_RANGE" => "bytes=0-3")

      assert_equal 206, res_206.status
      assert_equal StaticCacheControl::IMMUTABLE, res_206.headers["cache-control"]

      res_304 = request.get(
        "/spa-assets/app-f05679131b1ec5f3.css",
        "HTTP_IF_MODIFIED_SINCE" => res_200.headers["last-modified"]
      )

      assert_equal 304, res_304.status
      assert_equal StaticCacheControl::IMMUTABLE, res_304.headers["cache-control"]
    end
  end

  test "실제 ActionDispatch::Static을 거친 비해시 파일 200과 없는 해시 파일 404는 immutable로 바꾸지 않는다" do
    with_static_stack do |request|
      res_plain = request.get("/spa-assets/config.json")

      assert_equal 200, res_plain.status
      assert_equal StaticCacheControl::SHORT, res_plain.headers["cache-control"]

      res_404 = request.get("/spa-assets/missing-f05679131b1ec5f3.css")

      assert_equal 404, res_404.status
      assert_nil res_404.headers["cache-control"]
    end
  end

  test "정적 파일 서버보다 앞에 끼워 넣는다" do
    middlewares = Rails.application.middleware.middlewares

    assert_operator middlewares.index(StaticCacheControl), :<, middlewares.index(ActionDispatch::Static)
  end

  test "캐시 헤더 상수와 설정 헤더 값은 모두 문자열이다" do
    [ StaticCacheControl::SHORT, StaticCacheControl::IMMUTABLE ].each do |value|
      assert_kind_of String, value
      assert_predicate value, :frozen?
    end

    Rails.application.config.public_file_server.headers.each_value do |value|
      assert_kind_of String, value
    end
  end
end
