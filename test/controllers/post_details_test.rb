# frozen_string_literal: true

require "test_helper"

class PostDetailsTest < ActionDispatch::IntegrationTest
  setup do
    @reader = users(:jane)
    @short = posts(:root_post)
    @short.update!(slug: "detail-short")
  end

  test "public child URL cannot expose a draft root" do
    draft = posts(:blog_draft)
    child = Post.create!(user: @reader, body: "발행된 답글", parent: draft)

    get post_url(child)

    assert_response :not_found
    assert_not_includes response.body, draft.body
  end

  test "public reading pages do not expose unpublished descendants" do
    draft = Post.create!(user: @reader, body: "비공개 답글", status: :draft, parent: @short)

    get post_url(@short)

    assert_response :success
    assert_not_includes response.body, draft.body
  end

  test "feed rejects markup-only replies" do
    sign_in @reader
    assert_no_difference("Post.count") do
      post posts_url, params: { post: { parent_id: @short.id, body: "<p><br></p>" } }, as: :turbo_stream
    end
    assert_response :unprocessable_entity
  end

  test "feed composer retains turbo and blog switching" do
    sign_in @reader
    get feed_url

    assert_response :success
    assert_select "#post_form form[data-turbo='true']"
    assert_select "#post_form button[formaction=?]", new_blog_post_path
  end

  test "rate limited feed HTML redirects with localized feedback" do
    sign_in @reader

    exhaust_rate_limit do
      assert_no_difference("Post.count") { post posts_url, params: { post: { body: "댓글" } } }
    end
    assert_redirected_to root_url
    assert_equal I18n.t("posts.rate_limit_exceeded"), flash[:alert]
  end

  test "rate limited turbo feed keeps its error response" do
    sign_in @reader

    exhaust_rate_limit do
      assert_no_difference("Post.count") do
        post posts_url, params: { post: { body: "댓글" } }, as: :turbo_stream
      end
    end
    assert_response :too_many_requests
    assert_equal "Rate limit exceeded", JSON.parse(response.body)["error"]
  end

  # 한도는 IP가 아니라 회원 단위로 센다(#1059). Cloudflare 엣지 IP를 공유하는 다른 회원은 막히지 않는다.
  test "rate limit is counted per user" do
    sign_in @reader

    exhaust_rate_limit(only_user: users(:john)) do
      assert_difference("Post.count", 1) { post posts_url, params: { post: { body: "다른 회원 한도와 무관" } } }
    end

    exhaust_rate_limit(only_user: @reader) do
      assert_no_difference("Post.count") { post posts_url, params: { post: { body: "내 한도 초과" } } }
    end
    assert_equal I18n.t("posts.rate_limit_exceeded"), flash[:alert]
  end

  test "admins are exempt from the posting rate limit" do
    sign_in users(:admin)

    PostsController.cache_store.stub(:increment, ->(*, **) { flunk "관리자 요청은 한도 카운터를 올리지 않아야 한다" }) do
      assert_difference("Post.count", 1) { post posts_url, params: { post: { body: "관리자 글" } } }
    end
  end

  private

  # test env의 캐시는 null_store라 카운터가 쌓이지 않는다. 한도 초과를 increment 결과로 재현한다.
  def exhaust_rate_limit(only_user: nil, &)
    increment = ->(key, *, **) { only_user.nil? || key.end_with?(":#{only_user.id}") ? 21 : 1 }
    PostsController.cache_store.stub(:increment, increment, &)
  end
end
