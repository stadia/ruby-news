# frozen_string_literal: true

require "test_helper"

class BlogPostsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:john)
    @other_user = users(:jane)
    @draft = posts(:blog_draft)
    @published = posts(:blog_published)
  end

  test "requires authentication to create a draft" do
    post blog_posts_url

    assert_redirected_to new_user_session_url
  end

  test "first autosave creates the draft and returns the persisted urls" do
    sign_in @user

    assert_difference -> { Post.blog.draft.count }, 1 do
      post blog_posts_url, params: { post: { title: "초안", body: "<p>본문</p>" } }, as: :json
    end

    assert_response :success
    draft = Post.blog.draft.order(:id).last

    assert_equal @user, draft.user
    body = response.parsed_body

    assert_equal blog_post_path(draft, format: :json), body["save_url"]
    assert_equal publish_blog_post_path(draft), body["publish_url"]
  end

  test "publishing a new draft creates and publishes in one request" do
    sign_in @user

    assert_difference -> { Post.blog.published.count }, 1 do
      post blog_posts_url, params: { post: { title: "제목", body: "<p>본문</p>" }, publish: "1" }
    end

    published = Post.blog.published.order(:id).last

    assert_equal "제목", published.slug
    assert_redirected_to "http://example.com/@#{published.user.username}/blog/#{ERB::Util.url_encode("제목")}"
    follow_redirect!

    assert_response :success
  end

  test "publishing a new draft without a title re-renders the editor" do
    sign_in @user

    assert_no_difference -> { Post.blog.count } do
      post blog_posts_url, params: { post: { title: "", body: "<p>본문</p>" }, publish: "1" }
    end

    assert_response :unprocessable_entity
  end

  test "autosaves draft fields" do
    sign_in @user
    patch blog_post_url(@draft), params: {
      post: { title: "자동 저장 제목", body: "<p>자동 저장 본문</p>", tag_list: "ruby, rails" }
    }, as: :json

    assert_response :success
    assert_equal "자동 저장 제목", @draft.reload.title
    assert_equal [ "rails", "ruby" ], @draft.tag_list.sort
  end

  test "publishes a complete draft" do
    sign_in @user
    @draft.update!(title: "발행 제목", body: "<p>발행 본문</p>")
    patch publish_blog_post_url(@draft)

    assert_predicate @draft.reload, :published?
    assert_equal "발행-제목", @draft.slug
    assert_redirected_to user_profile_blog_post_url(username: @draft.user.username, slug: @draft)
    assert_not_nil @draft.published_at
  end

  test "autosaved draft publishes under a slug from the title at publish time" do
    sign_in @user
    post blog_posts_url, params: { post: { title: "처음 제목", body: "<p>본문</p>" } }, as: :json
    draft = Post.blog.draft.order(:id).last
    patch blog_post_url(draft, format: :json), params: { post: { title: "바뀐 제목 & 발행" } }, as: :json

    patch publish_blog_post_url(draft)

    assert_equal "바뀐-제목-발행", draft.reload.slug
    assert_redirected_to user_profile_blog_post_url(username: @user.username, slug: "바뀐-제목-발행")
    follow_redirect!

    assert_response :success
  end

  test "failed publish keeps the editor pointed at the saved draft slug" do
    sign_in @user
    @draft.update!(title: "", body: "<p>본문</p>")

    patch publish_blog_post_url(@draft), params: { post: { title: "" } }

    assert_response :unprocessable_entity
    assert_select "form[action='#{blog_post_path(@draft)}']"
    assert_equal "lf-draft-fixture", @draft.reload.slug
  end

  test "does not publish incomplete draft" do
    sign_in @user
    @draft.update!(title: "", body: "<p>본문</p>")
    patch publish_blog_post_url(@draft)

    assert_response :unprocessable_entity
    assert_predicate @draft.reload, :draft?
  end

  test "updates a published blog post" do
    sign_in @user
    patch blog_post_url(@published), params: {
      post: { title: "수정된 제목", body: "<p>수정된 본문</p>" }
    }

    assert_redirected_to user_profile_blog_post_url(username: @published.user.username, slug: "lf-published-fixture")
    assert_equal "수정된 제목", @published.reload.title
    assert_equal "lf-published-fixture", @published.slug
  end

  test "한글 slug로 발행한 글의 관리 경로에서 수정할 수 있다" do
    sign_in @user
    @draft.update!(title: "한글 관리", body: "<p>본문</p>")
    @draft.publish!
    path = "/blog_posts/#{ERB::Util.url_encode("한글-관리")}"

    patch path, params: { post: { title: "수정 제목" } }

    assert_response :redirect
    assert_equal "한글-관리", @draft.reload.slug
  end
end
