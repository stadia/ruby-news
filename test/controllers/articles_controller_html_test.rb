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

  # 등록 화면은 SPA 셸이 응답하게 바뀌는 중이다(Task 7). 라우트에서 빠진 Rails 화면은 컨트롤러 직접 호출로 유지한다.
  test "GET new renders intake form for authenticated user" do
    sign_in(users(:john))

    get :new

    assert_response :success
    assert_select "h1", text: "새 글 등록"
    assert_select "form[action='#{articles_path}']"
    assert_select "input[name='article[url]']"
    assert_select "a[href='#{articles_path}']", text: "목록으로 돌아가기"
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

  test "GET index delegates Ruby-News result composition to Articles::Search" do
    calls = []
    original_index_html = Articles::Search.method(:index_html)

    Articles::Search.stub(:index_html, lambda { |**arguments|
      calls << arguments
      original_index_html.call(**arguments)
    }) do
      get :index, params: { search: "  Ruby  " }
    end

    assert_response :success
    assert_equal 1, calls.size
    assert_equal "Ruby", calls.first[:search]
    assert_respond_to calls.first[:pagy], :call
  end

  test "GET index renders search tabs only when search has a value" do
    get :index, params: { search: "  Ruby  " }

    assert_response :success
    assert_select "[role='tablist']"
    assert_select "a[role='tab'][href='#{articles_path(source: "ruby_news", search: "Ruby")}'][aria-selected='true'][aria-current='page']",
      text: I18n.t("articles.index.tabs.ruby_news")
    assert_select "a[role='tab'][href='#{articles_path(source: "google", search: "Ruby")}'][aria-selected='false']",
      text: I18n.t("articles.index.tabs.google")
    assert_select "[data-controller='google-search']", count: 0
    assert_select "#articlesList"
  end

  test "GET index with Google source renders search mount with correct attributes" do
    get :index, params: { source: "google", search: "  Ruby on Rails  " }

    assert_response :success
    assert_select "[data-controller='google-search'][data-google-search-engine-id-value='119e8b7b7b2f64488'][data-google-search-query-value='Ruby on Rails']"
    assert_select "[data-google-search-error-message-value='#{I18n.t("articles.index.google.error")}']"
    assert_select "[data-google-search-target='loading']", text: I18n.t("articles.index.google.loading")
    assert_select "[data-google-search-target='container']"
    assert_select "[data-google-search-target='error'][hidden]"
    assert_select "[data-controller='google-search'] script[src]", count: 0
  end

  test "GET index with Google source shows correct tab state and hides article content" do
    get :index, params: { source: "google", search: "  Ruby on Rails  " }

    assert_response :success
    assert_select "a[role='tab'][href='#{articles_path(source: "ruby_news", search: "Ruby on Rails")}'][aria-selected='false']",
      text: I18n.t("articles.index.tabs.ruby_news")
    assert_select "a[role='tab'][href='#{articles_path(source: "google", search: "Ruby on Rails")}'][aria-selected='true'][aria-current='page']",
      text: I18n.t("articles.index.tabs.google")
    assert_select "#articlesList", count: 0
    assert_select "script[type='application/ld+json']", count: 0
  end

  test "GET index treats unknown source as Ruby-News" do
    get :index, params: { source: "unknown", search: "Ruby" }

    assert_response :success
    assert_select "a[role='tab'][aria-selected='true'][aria-current='page']", text: I18n.t("articles.index.tabs.ruby_news")
    assert_select "[data-controller='google-search']", count: 0
    assert_select "#articlesList"
  end

  test "GET index skips article like and sidebar tag queries for Google source" do
    sql_queries = capture_sql_queries do
      get :index, params: { source: "google", search: "Ruby" }
    end

    assert_response :success
    assert_empty sql_queries.grep(/FROM "articles"/)
    assert_empty sql_queries.grep(/FROM "likes"/)
    assert_empty sql_queries.grep(/FROM "tags"/)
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

  def capture_sql_queries
    queries = []
    callback = lambda do |_name, _start, _finish, _id, payload|
      next if payload[:name] == "SCHEMA"

      queries << payload[:sql] if payload[:sql]
    end

    ActiveSupport::Notifications.subscribed(callback, "sql.active_record") do
      yield
    end

    queries
  end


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
