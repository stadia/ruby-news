# frozen_string_literal: true

require "test_helper"

# SPA 셸(1단계-C)이 /articles·/others·/tag/:keyword·/articles/:slug HTML 요청을 가져갔다.
# ArticlesController#index/others/tag/show와 Phlex 화면은 롤백 대비로 남아 있으므로,
# 라우팅을 거치지 않는 functional 테스트로 화면 렌더링을 계속 검증한다.
class ArticlesControllerHtmlTest < ActionController::TestCase
  include Devise::Test::ControllerHelpers

  tests ArticlesController

  # fixture에는 summary_body가 없어 본문 렌더 경로가 테스트되지 않았고, 상수 해석 오류(#1206 후 운영 500)를 놓쳤다.
  test "GET show는 요약 본문 마크다운을 sanitize한 HTML로 렌더링한다" do
    article = articles(:ruby_article)
    article.update_columns(summary_body: "## 성능 향상\n\n<script>alert(1)</script>YJIT 개선")

    get :show, params: { id: article.to_param }

    assert_response :success
    assert_select "#article-detail-body h2", text: "성능 향상"
    assert_select "#article-detail-body script", count: 0
  end

  test "GET index lists recent blog posts above tags" do
    get :index

    assert_response :success
    assert_select "aside.recent-blog-posts-sidebar + aside.tags-sidebar"
    assert_select "aside.recent-blog-posts-sidebar a[href=?]",
                  user_profile_blog_post_path(username: users(:john).username, slug: posts(:blog_published)), text: /발행된 긴 글/
  end

  test "GET others lists recent blog posts above tags" do
    get :others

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

  test "GET others preloads liked articles for signed in user" do
    user = users(:john)
    article = Article.new(
      title: "Other article",
      title_ko: "기타 기사",
      url: "https://example.com/other-article",
      origin_url: "https://example.com/other-article",
      host: "example.com",
      slug: "other-article",
      published_at: 10.days.ago,
      created_at: 10.days.ago,
      is_related: false,
      user: user,
      site: sites(:hn_site)
    )
    article.stub(:generate_metadata, nil) { article.save! }
    Like.create!(actor: user.fedipub_actor, likeable: article, created_at: Time.current)
    sign_in(user)

    like_queries = capture_like_queries do
      get :others
    end

    assert_response :success
    assert_includes @response.body, "Other article"
    assert_equal 1, like_queries.size
    assert_select "aside.tags-sidebar"
    assert_select "a[href='#{tag_path(tags(:rails_tag).name)}']", text: /#rails/
  end

  test "GET tag filters articles by keyword" do
    article = articles(:ruby_article)
    article.tag_list.add("ruby")
    article.save!

    get :tag, params: { keyword: "ruby" }

    assert_response :success
    assert_select "h1", text: "#ruby"
    assert_select "#articlesList", text: /#{Regexp.escape(article.title_ko)}/
    assert_select "a[href='#{tag_path("ruby")}']", text: /#ruby/
  end

  test "GET tag supports dotted keywords" do
    article = articles(:ruby_article)
    article.tag_list.add("ruby-3.4")
    article.save!

    get :tag, params: { keyword: "ruby-3.4" }

    assert_response :success
    assert_select "h1", text: "#ruby-3.4"
    assert_select "#articlesList", text: /#{Regexp.escape(article.title_ko)}/
  end

  test "GET show returns 200 with article title" do
    article = articles(:ruby_article)
    get :show, params: { id: article.to_param }

    assert_response :success
    assert_select "article"
    assert_select "h1", text: /#{Regexp.escape(article.title_ko)}/
  end

  test "GET show ranks only kept confirmed similar articles and limits results to four" do
    article = articles(:ruby_article)
    embedding = [ 1.0 ] + Array.new(3071, 0.0)
    article.update_columns(embedding: embedding)
    candidates = %i[korean_content_article youtube_ruby_talk site_only_article similar_article one].map.with_index do |fixture, index|
      candidate = articles(fixture)
      candidate.update_columns(title_ko: "유사 기사 #{index}", embedding: [ 1.0, (index + 1) * 0.1 ] + Array.new(3070, 0.0))
      candidate
    end
    articles(:two).update_columns(title_ko: "삭제된 유사 기사", embedding: embedding, deleted_at: Time.current)
    articles(:unnormalized_url_article).update_columns(title_ko: nil, embedding: embedding)

    get :show, params: { id: article.to_param }

    assert_response :success
    assert_select "h2", text: I18n.t("articles.show.related_heading")
    candidates.first(4).each { |candidate| assert_select "h3", text: candidate.title_ko }
    assert_select "h3", text: candidates.last.title_ko, count: 0
    assert_select "h3", text: article.title_ko, count: 0
    assert_select "h3", text: "삭제된 유사 기사", count: 0
    assert_select "h3", text: articles(:unnormalized_url_article).title, count: 0
  end

  test "GET show without summary key items does not render an empty summary box" do
    article = articles(:site_only_article)
    article.update!(summary_key: nil, summary_key_ja: nil)

    get :show, params: { id: article.to_param }

    assert_response :success
    assert_select "h2", text: I18n.t("articles.show.summary_heading"), count: 0
  end

  test "GET others renders pagination and push notification modal when multiple pages exist" do
    user = users(:john)

    35.times do |index|
      article = Article.new(
        title: "Paginated article #{index}",
        title_ko: "페이지 기사 #{index}",
        url: "https://example.com/paginated-article-#{index}",
        origin_url: "https://example.com/paginated-article-#{index}",
        host: "example.com",
        slug: "paginated-article-#{index}",
        published_at: (4.days + index.minutes).ago,
        created_at: (4.days + index.minutes).ago,
        is_related: false,
        user: user,
        site: sites(:ruby_weekly)
      )
      article.stub(:generate_metadata, nil) { article.save! }
    end

    Configs::WebPush.stub(:configured?, true) do
      Configs::WebPush.stub(:public_key, "test-public-key") do
        sign_in(user)
        get :others

        assert_response :success
        assert_includes @response.body, "알림 설정"
        assert_includes @response.body, "나중에 하기"
        assert_includes @response.body, "First"
        assert_includes @response.body, "Prev"
        assert_includes @response.body, "Next"
        assert_includes @response.body, "Last"
      end
    end
  end

  test "discarded comment does not appear in article comments" do
    article = articles(:ruby_article)
    comment = Post.create!(body: "삭제될 댓글", user: users(:john), article: article, post_type: :comment, status: :published)
    comment.discard!

    get :show, params: { id: article.to_param }

    assert_response :success
    assert_not_includes response.body, "삭제될 댓글"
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
