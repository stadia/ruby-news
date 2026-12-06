# frozen_string_literal: true

require "test_helper"

class PostRepliesTest < ActiveSupport::TestCase
  setup do
    @john = users(:john)
    @jane = users(:jane)
    @root = Post.create!(body: "원글", user: @jane, article: articles(:ruby_article))
  end

  test "발행된 짧은 답글로 저장하고 부모 작성자 멘션을 넣는다" do
    root = Post.create!(body: "기사 없는 원글", user: @jane)

    reply = PostReplies.create(user: @john, parent_id: root.id, body: "답글")

    assert_predicate reply, :persisted?
    assert_predicate reply, :short?
    assert_predicate reply, :published?
    assert_not_nil reply.published_at
    assert_equal root, reply.parent
    assert_includes reply.body, %(href="#{@jane.fedipub_actor.profile_url}")
  end

  test "root의 기사를 잇는다(기사 글은 모델 규칙으로 comment가 된다)" do
    reply = PostReplies.create(user: @john, parent_id: @root.id, body: "답글")

    assert_predicate reply, :persisted?
    assert_equal @root.article_id, reply.article_id
    assert_predicate reply, :comment?
  end

  test "초안 부모나 폐기된 root면 RecordNotFound" do
    draft = Post.create!(body: "초안", user: @jane, status: :draft)
    assert_raises(ActiveRecord::RecordNotFound) { PostReplies.create(user: @john, parent_id: draft.id, body: "답글") }

    child = Post.create!(body: "자식", user: @jane, parent: @root)
    @root.discard
    assert_raises(ActiveRecord::RecordNotFound) { PostReplies.create(user: @john, parent_id: child.id, body: "답글") }
  end

  test "조상 중 초안이 있으면 InvalidParent" do
    middle = Post.create!(body: "중간 초안", user: @jane, parent: @root, status: :draft)
    parent = Post.create!(body: "공개 자식", user: @jane, parent: middle)

    assert_raises(PostReplies::InvalidParent) { PostReplies.create(user: @john, parent_id: parent.id, body: "답글") }
  end

  test "빈 본문은 저장하지 않고 errors를 담는다" do
    reply = PostReplies.create(user: @john, parent_id: @root.id, body: "")

    assert_not reply.persisted?
    assert_predicate reply.errors, :any?
  end

  test "기사에 연결된 댓글은 CommentThread::MAX_DEPTH를 넘으면 InvalidParent" do
    depth_one = Post.create!(body: "깊이 1 댓글", user: @jane, parent: @root, article: @root.article)

    assert_raises(PostReplies::InvalidParent) do
      PostReplies.create(user: @john, parent_id: depth_one.id, body: "깊은 답글")
    end
  end

  test "폐기된 기사에 연결된 글의 답글은 InvalidParent" do
    @root.article.discard

    assert_raises(PostReplies::InvalidParent) do
      PostReplies.create(user: @john, parent_id: @root.id, body: "답글")
    end
  end

  test "기사가 없는 일반 글 스레드는 CommentThread::MAX_DEPTH보다 깊어도 저장한다" do
    plain_root = Post.create!(body: "일반 원글", user: @jane)
    deepest = (CommentThread::MAX_DEPTH + 1).times.reduce(plain_root) { |parent, i| Post.create!(body: "답글 #{i}", user: @jane, parent:) }

    reply = PostReplies.create(user: @john, parent_id: deepest.id, body: "깊은 답글")

    assert_predicate reply, :persisted?
    assert_operator reply.reload.depth, :>, CommentThread::MAX_DEPTH
  end
end
