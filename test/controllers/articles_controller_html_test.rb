# frozen_string_literal: true

require "test_helper"

# 라우팅을 거치지 않고 ArticlesController에 남은 Rails 응답(검색 목록, 상세 HTML 리다이렉트)을 검증한다.
# 기사 목록·상세·태그·others 화면은 SPA(web/)가 그리고, 라우트 우선순위는 spa_controller_test가 맡는다.
class ArticlesControllerHtmlTest < ActionController::TestCase
  include Devise::Test::ControllerHelpers

  tests ArticlesController

  # 상세 HTML은 SPA 셸이 그린다. 확장자 등으로 articles#show에 HTML 요청이 와도 SPA 상세 경로로 보낸다.
  test "GET show HTML은 SPA 상세 경로로 영구 리다이렉트한다" do
    article = articles(:ruby_article)

    get :show, params: { id: article.to_param }

    assert_response :moved_permanently
    assert_redirected_to article_path(article)
  end

  test "GET index lists recent blog posts above tags" do
    get :index

    assert_response :success
    assert_select "aside.recent-blog-posts-sidebar + aside.tags-sidebar"
    assert_select "aside.recent-blog-posts-sidebar a[href=?]",
                  user_profile_blog_post_path(username: users(:john).username, slug: posts(:blog_published)), text: /발행된 긴 글/
  end

  test "GET index defaults to Ruby-News search results" do
    get :index

    assert_response :success
    assert_select "[role='tablist']", count: 0
    assert_select "[data-controller='google-search']", count: 0
    assert_select "#articlesList"
    assert_select "script[src*='cse.google.com']", count: 0
  end

  test "GET index ignores Google source when search is blank" do
    get :index, params: { source: "google", search: "   " }

    assert_response :success
    assert_select "[role='tablist']", count: 0
    assert_select "[data-controller='google-search']", count: 0
    assert_select "#articlesList"
  end

  test "GET index preloads liked articles for signed in user" do
    user = users(:john)
    articles = 10.times.map do |index|
      article = Article.new(
        title: "Indexed article #{index}",
        title_ko: "인덱스 기사 #{index}",
        url: "https://example.com/indexed-article-#{index}",
        origin_url: "https://example.com/indexed-article-#{index}",
        host: "example.com",
        slug: "indexed-article-#{index}",
        published_at: (20 - index).days.ago,
        created_at: (20 - index).days.ago,
        is_related: true,
        user: user,
        site: sites(:ruby_weekly)
      )
      article.stub(:generate_metadata, nil) { article.save! }
      article
    end
    article = articles.first
    Like.create!(actor: user.fedipub_actor, likeable: article, created_at: Time.current)
    sign_in(user)

    like_queries = capture_like_queries do
      get :index
    end

    assert_response :success
    assert_includes @response.body, article.title_ko
    assert_equal 1, like_queries.size
    assert_select "aside.tags-sidebar"
    assert_select "a[href='#{tag_path(tags(:ruby_tag).name)}']", text: /#ruby/
  end

  private

  def capture_like_queries
    queries = []
    callback = lambda do |_name, _start, _finish, _id, payload|
      sql = payload[:sql]
      next unless sql&.include?('"likes"')
      next unless payload[:name] != "SCHEMA"

      queries << sql
    end

    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      yield
    end

    queries
  end
end
