# frozen_string_literal: true

require "test_helper"

class PostThreadsTest < ActiveSupport::TestCase
  setup do
    @john = users(:john)
    @jane = users(:jane)
    @root = Post.create!(body: "원글", user: @john)
    @reply = Post.create!(body: "답글", user: @jane, parent: @root)
    @nested = Post.create!(body: "답글의 답글", user: @john, parent: @reply)
  end

  def blog(user: @john, status: :published, slug: "post-threads-blog")
    Post.create!(title: "긴 글", body: "<p>본문</p>", user:, post_type: :blog, status:,
                 published_at: (Time.current if status == :published), slug:)
  end

  test "find_short는 root와 [depth, created_at, id] 순 스레드를 돌려준다" do
    same_time = @reply.created_at
    same_time_reply = Post.create!(body: "같은 시각 답글", user: @jane, parent: @root, created_at: same_time)

    loaded = PostThreads.find_short(slug: @root.slug, viewer: nil)

    assert_equal @root, loaded.post
    assert_equal @root, loaded.root
    assert_equal [ @root, @reply, same_time_reply, @nested ], loaded.posts
  end

  test "답글의 slug로 찾으면 root가 원글이다" do
    loaded = PostThreads.find_short(slug: @nested.slug, viewer: nil)

    assert_equal @nested, loaded.post
    assert_equal @root, loaded.root
  end

  test "slug가 비어 있는 옛 글은 id 문자열로 찾는다" do
    @root.update_column(:slug, nil)

    loaded = PostThreads.find_short(slug: @root.id.to_s, viewer: nil)

    assert_equal @root, loaded.post
    assert_equal @root, loaded.root
  end

  test "find_short는 블로그·폐기 글·남의 초안을 찾지 않는다" do
    assert_raises(ActiveRecord::RecordNotFound) { PostThreads.find_short(slug: blog.slug, viewer: @john) }

    @reply.discard
    assert_raises(ActiveRecord::RecordNotFound) { PostThreads.find_short(slug: @reply.slug, viewer: @jane) }

    @root.update!(status: :draft)
    assert_raises(ActiveRecord::RecordNotFound) { PostThreads.find_short(slug: @root.slug, viewer: @jane) }
    assert_raises(ActiveRecord::RecordNotFound) { PostThreads.find_short(slug: @root.slug, viewer: nil) }
  end

  test "초안 root의 발행된 자식은 비로그인과 타인에게 노출하지 않는다" do
    @root.update!(status: :draft)

    assert_raises(ActiveRecord::RecordNotFound) { PostThreads.find_short(slug: @reply.slug, viewer: nil) }
    assert_raises(ActiveRecord::RecordNotFound) { PostThreads.find_short(slug: @reply.slug, viewer: @jane) }
    assert_equal @root, PostThreads.find_short(slug: @reply.slug, viewer: @john).root
  end

  test "본인 초안은 찾지만 초안 자식은 본인에게도 스레드에 없다" do
    @root.update!(status: :draft)
    draft_child = Post.create!(body: "초안 답글", user: @john, parent: @root, status: :draft)

    loaded = PostThreads.find_short(slug: @root.slug, viewer: @john)

    assert_equal @root, loaded.root
    assert_not_includes loaded.posts, draft_child
  end

  test "find_blog는 표기가 다른 slug로도 같은 글을 찾고 다른 사용자 username이면 404" do
    post = blog

    assert_equal post, PostThreads.find_blog(username: @john.username, slug: post.slug.upcase, viewer: nil).post
    assert_raises(ActiveRecord::RecordNotFound) do
      PostThreads.find_blog(username: @jane.username, slug: post.slug, viewer: nil)
    end
  end

  test "liked_ids·boosted_ids는 viewer가 없으면 비고, viewer가 반응한 글 id를 담는다" do
    assert_empty PostThreads.find_short(slug: @root.slug, viewer: nil).liked_ids
    assert_empty PostThreads.find_short(slug: @root.slug, viewer: nil).boosted_ids

    @jane.like!(@reply)
    @jane.boost!(@root)
    loaded = PostThreads.find_short(slug: @root.slug, viewer: @jane)

    assert_equal [ @reply.id ], loaded.liked_ids
    assert_equal [ @root.id ], loaded.boosted_ids
  end

  test "viewable?는 kept·published이거나 본인 초안일 때만 참이다" do
    @root.update!(status: :draft)

    assert PostThreads.viewable?(@root, @john)
    assert_not PostThreads.viewable?(@root, @jane)
    assert_not PostThreads.viewable?(@root, nil)
    assert PostThreads.viewable?(@reply, nil)
  end
end
