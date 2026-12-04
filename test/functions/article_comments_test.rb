# frozen_string_literal: true

require "test_helper"

class ArticleCommentsTest < ActiveSupport::TestCase
  setup do
    @article = articles(:ruby_article)
    @user = users(:john)
  end

  def comment(article: @article, parent: nil)
    ArticleComments.create(article, user: @user, body: "댓글", parent_id: parent&.id)
  end

  test "루트 댓글을 발행 상태로 만든다" do
    post = comment

    assert_predicate post, :persisted?
    assert post.comment? && post.published?
    assert_not_nil post.published_at
    assert_nil post.parent_id
  end

  test "같은 기사의 루트 댓글에 답글을 단다" do
    root = comment

    assert_equal root, comment(parent: root).parent
  end

  test "답글의 답글, 다른 기사의 댓글, 없는 댓글에는 답글을 달지 않는다" do
    reply = comment(parent: comment)
    other = comment(article: articles(:korean_content_article))

    [ reply.id, other.id, 0 ].each do |parent_id|
      post = ArticleComments.create(@article, user: @user, body: "답글", parent_id:)

      assert_not post.persisted?, "parent_id=#{parent_id}"
      assert ArticleComments.invalid_parent?(post)
    end
  end

  test "본문이 비면 저장하지 않고 답글 대상 오류로 보지 않는다" do
    post = ArticleComments.create(@article, user: @user, body: "", parent_id: nil)

    assert_not post.persisted?
    assert_not ArticleComments.invalid_parent?(post)
  end

  test "작성자만 지울 수 있다" do
    post = comment

    assert ArticleComments.deletable_by?(post, @user)
    assert_not ArticleComments.deletable_by?(post, users(:jane))
    assert_not ArticleComments.deletable_by?(post, nil)
  end
end
