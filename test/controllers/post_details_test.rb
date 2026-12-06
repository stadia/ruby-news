# frozen_string_literal: true

require "test_helper"

class PostDetailsTest < ActionDispatch::IntegrationTest
  setup do
    @reader = users(:jane)
  end

  test "public child URL cannot expose a draft root" do
    draft = posts(:blog_draft)
    child = Post.create!(user: @reader, body: "발행된 답글", parent: draft)

    get post_url(child)

    assert_response :not_found
    assert_not_includes response.body, draft.body
  end
end
