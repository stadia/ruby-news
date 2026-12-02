# frozen_string_literal: true

require "test_helper"

class SpaControllerTest < ActionDispatch::IntegrationTest
  FIXTURE_SHELL = Rails.root.join("test/fixtures/files/spa_index.html")

  setup { SpaController.shell_path = FIXTURE_SHELL }
  teardown { SpaController.shell_path = nil }

  test "기사 상세는 SPA 셸에 기사 meta와 JSON-LD를 주입한다" do
    get "/articles/#{articles(:ruby_article).slug}"

    assert_response :success
    assert_includes response.body, %(src="/spa-assets/news-spa-test.js")
    assert_select "title", articles(:ruby_article).display_title
    assert_select %(meta[property="og:type"][content="article"])
    assert_match(/"@type":\s*"NewsArticle"/, response.body)
    refute_includes response.body, "<!--HEAD-->"
  end

  test "셸의 viewport는 하나만 남는다" do
    get "/articles"

    assert_select %(meta[name="viewport"]), count: 1
  end

  test "html lang을 요청 locale로 바꾼다" do
    host! "ruby-news.jp"
    get "/articles"

    assert_includes response.body, %(<html lang="ja">)
  end

  test "목록·others·태그 경로를 셸로 응답한다" do
    [ "/articles", "/others", "/tag/ruby", "/tag/ruby-3.4" ].each do |path|
      get path

      assert_response :success, path
      assert_includes response.body, "news-spa-test.js", path
    end
  end

  test "검색어가 있는 목록은 기존 Rails 화면이 맡는다" do
    get "/articles", params: { search: "ruby" }

    assert_response :success
    refute_includes response.body, "news-spa-test.js"
  end

  test "기사 등록 화면과 마크다운 응답은 기존 경로를 유지한다" do
    sign_in_as users(:john)
    get "/articles/new"

    assert_response :success
    refute_includes response.body, "news-spa-test.js"

    get "/articles/#{articles(:ruby_article).slug}.md"

    assert_response :success
    assert_equal "text/markdown", response.media_type
  end

  test "없는 기사는 404" do
    get "/articles/no-such-article"

    assert_response :not_found
  end
end
