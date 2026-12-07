# frozen_string_literal: true

require "test_helper"

# HTML 전용 엔드포인트가 JSON 요청에 200 + HTML로 답하던 회귀를 막는다.
#
# 이 컨트롤러들은 `render Views::Foo.new(...)`로 Phlex 뷰를 **명시적으로**
# 렌더링한다. 일반 Rails `render`라면 `.json` 템플릿이 없어 UnknownFormat이
# 나지만 명시 렌더링에는 그 안전망이 없어, 클라이언트가 JSON 성공으로 오인한 뒤
# 파싱에서 깨졌다. `WebOnlyFormats`가 조회 전에 406으로 끊는다.
class WebOnlyFormatsTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:john)
    @article = articles(:ruby_article)
    @post = Post.create!(body: "web only formats post", user: @user)
  end

  def html_only_paths
    {
      "spa#show (home)" => "/",
      "spa#show (about)" => "/about",
      "spa#show (terms)" => "/terms",
      "spa#show (privacy_policy)" => "/privacy-policy",
      "spa#show (articles)" => "/articles",
      "spa#show (article)" => "/articles/#{@article.to_param}",
      "spa#show (others)" => "/others",
      "articles#new" => "/articles/new",
      "spa#show (profile)" => "/@#{@user.username}",
      "spa#show (profile posts)" => "/@#{@user.username}/posts",
      "posts#show" => "/posts/#{@post.to_param}",
      "spa#show (blog_manage)" => "/account/blog",
      "spa#show (blog_new)" => "/blog_posts/new",
      "spa#show (blog_edit)" => "/blog_posts/#{posts(:blog_draft).slug}/edit",
      "actors#lookup" => "/actors/lookup"
    }
  end

  test "HTML 전용 엔드포인트는 Accept: application/json을 406으로 끊는다" do
    sign_in_as(@user)

    html_only_paths.each do |label, path|
      get path, as: :json

      assert_response :not_acceptable, "#{label} (#{path})이 JSON 요청에 #{response.status}로 답했다"
    end
  end

  test "HTML 전용 엔드포인트는 같은 경로의 HTML 요청에는 정상 응답한다" do
    sign_in_as(@user)

    html_only_paths.each do |label, path|
      get path

      assert_response :success, "#{label} (#{path})이 HTML 요청에 #{response.status}로 답했다"
      assert_equal "text/html", response.media_type, "#{label} (#{path})"
    end
  end

  test "의도적으로 비-HTML을 내놓는 엔드포인트는 그대로 둔다" do
    expected = {
      "/rss" => "application/rss+xml",
      "/llms.txt" => "text/plain",
      "/robots.txt" => "text/plain"
    }

    expected.each do |path, media_type|
      get path

      assert_response :success, path
      assert_equal media_type, response.media_type, path
    end
  end

  test "초안 자동저장 JSON은 계속 동작한다" do
    sign_in_as(@user)

    post blog_posts_path, params: { post: { body: "draft body" } }, as: :json

    assert_response :success
    assert_nothing_raised { JSON.parse(response.body) }
  end

  test "인증된 JSON 쓰기 요청은 부작용 없이 406으로 끊긴다" do
    sign_in_as(@user)
    draft = posts(:blog_draft)

    patch publish_blog_post_path(draft), as: :json

    assert_response :not_acceptable
    assert_predicate draft.reload, :draft?
  end

  test "articles#show의 .md 표현은 계속 제공된다" do
    get article_path(@article, format: :md)

    assert_response :success
    assert_equal "text/markdown", response.media_type
  end

  # 자동저장 액션은 가드를 끄는 게 아니라 지원 포맷(html·turbo_stream·json)만
  # 넓힌 것이다. 나머지 미지원 포맷은 저장 **전에** 끊겨야 한다.
  test "초안 생성은 미지원 포맷 요청에 부작용 없이 406으로 끊긴다" do
    sign_in_as(@user)

    assert_no_difference("Post.count") do
      post blog_posts_path,
           params: { post: { body: "xml draft" } },
           headers: { "Accept" => "application/xml" }
    end

    assert_response :not_acceptable
  end

  test "초안 수정은 미지원 포맷 요청에 부작용 없이 406으로 끊긴다" do
    sign_in_as(@user)
    draft = posts(:blog_draft)
    original_body = draft.body

    patch blog_post_path(draft),
          params: { post: { body: "xml updated" } },
          headers: { "Accept" => "application/xml" }

    assert_response :not_acceptable
    assert_equal original_body, draft.reload.body
  end

  test "초안 수정 JSON은 계속 동작한다" do
    sign_in_as(@user)
    draft = posts(:blog_draft)

    patch blog_post_path(draft), params: { post: { body: "json updated" } }, as: :json

    assert_response :success
    assert_equal "ok", JSON.parse(response.body)["status"]
    assert_equal "json updated", draft.reload.body
  end
end
