# frozen_string_literal: true

require "test_helper"

class ProfileActivityTest < ActiveSupport::TestCase
  PAGY = ->(rel) {
    pagy = Pagy::Offset.new(count: rel.count, page: 1)
    [ pagy, rel.offset(pagy.offset).limit(pagy.limit).to_a ]
  }

  setup do
    @owner = users(:korean_user) # 픽스처 글이 없는 사용자
    @jane = users(:jane)
    @article = articles(:ruby_article)
  end

  def page(tab, user: @owner, viewer: nil)
    ProfileActivity.page(user:, tab:, viewer:, pagy: PAGY)
  end

  test "posts tab uses standalone visible posts newest first" do
    older = Post.create!(body: "옛 글", user: @owner, created_at: 2.days.ago)
    newer = Post.create!(body: "새 글", user: @owner, created_at: 1.day.ago)
    Post.create!(body: "기사 연결 글", user: @owner, article: @article)
    Post.create!(body: "초안", user: @owner, status: :draft)
    Post.create!(body: "폐기", user: @owner).discard

    assert_equal [ newer, older ], page(:posts).items
  end

  test "comments tab includes kept comments only" do
    kept = Post.create!(body: "댓글", user: @owner, article: @article, post_type: :comment)
    Post.create!(body: "지운 댓글", user: @owner, article: @article, post_type: :comment).discard

    assert_equal [ kept ], page(:comments).items
  end

  test "blog tab orders published blogs by published_at desc" do
    old_blog = Post.create!(title: "옛 블로그", body: "<p>a</p>", user: @owner, post_type: :blog, status: :published,
                            published_at: 2.days.ago, slug: "pa-old")
    new_blog = Post.create!(title: "새 블로그", body: "<p>b</p>", user: @owner, post_type: :blog, status: :published,
                            published_at: 1.day.ago, slug: "pa-new")
    Post.create!(title: "초안 블로그", body: "<p>c</p>", user: @owner, post_type: :blog, status: :draft, slug: "pa-draft")

    assert_equal [ new_blog, old_blog ], page(:blog).items
  end

  test "blog tab excludes a published blog that was discarded" do
    kept = Post.create!(title: "남는 블로그", body: "<p>a</p>", user: @owner, post_type: :blog, status: :published,
                        published_at: 2.days.ago, slug: "pa-kept")
    Post.create!(title: "지운 블로그", body: "<p>b</p>", user: @owner, post_type: :blog, status: :published,
                 published_at: 1.day.ago, slug: "pa-gone").discard

    assert_equal [ kept ], page(:blog).items
  end

  test "boosts tab drops discarded articles and invisible posts" do
    actor = @owner.fedipub_actor
    visible_post = Post.create!(body: "정상 글", user: @jane)
    draft_post = Post.create!(body: "초안 글", user: @jane, status: :draft)
    discarded_article = articles(:youtube_ruby_talk)
    Boost.create!(actor:, boostable: @article, created_at: 4.minutes.ago)
    Boost.create!(actor:, boostable: discarded_article, created_at: 3.minutes.ago)
    Boost.create!(actor:, boostable: visible_post, created_at: 2.minutes.ago)
    Boost.create!(actor:, boostable: draft_post, created_at: 1.minute.ago)
    discarded_article.discard

    result = page(:boosts)

    assert_equal [ visible_post, @article ], result.items
    assert_equal 4, result.pagy.count
  end

  test "likes tab drops discarded articles and invisible posts" do
    actor = @owner.fedipub_actor
    visible_post = Post.create!(body: "정상 글", user: @jane)
    draft_post = Post.create!(body: "초안 글", user: @jane, status: :draft)
    discarded_article = articles(:youtube_ruby_talk)
    Like.create!(actor:, likeable: @article, created_at: 4.minutes.ago)
    Like.create!(actor:, likeable: discarded_article, created_at: 3.minutes.ago)
    Like.create!(actor:, likeable: visible_post, created_at: 2.minutes.ago)
    Like.create!(actor:, likeable: draft_post, created_at: 1.minute.ago)
    discarded_article.discard

    result = page(:likes)

    assert_equal [ visible_post, @article ], result.items
    assert_equal 4, result.pagy.count
  end

  test "liked and boosted ids follow the viewer" do
    post = Post.create!(body: "부스트된 글", user: @jane)
    Boost.create!(actor: @owner.fedipub_actor, boostable: post)

    assert_equal [], page(:boosts).boosted_ids["Post"]
    assert_equal [], page(:boosts, viewer: @jane).boosted_ids["Post"]
    assert_equal [ post.id ], page(:boosts, viewer: @owner).boosted_ids["Post"]

    @jane.like!(post)

    assert_equal [ post.id ], page(:boosts, viewer: @jane).liked_ids["Post"]
    assert_equal [], page(:boosts, viewer: @jane).liked_ids["Article"]
  end

  test "user without actor has empty boosts" do
    @owner.fedipub_actor.destroy!

    result = page(:boosts, user: @owner.reload)

    assert_equal [], result.items
    assert_equal 0, result.pagy.count
  end

  # PostSerializer가 읽는 parent 작성자·user actor·아바타까지 미리 불러와야 항목 수만큼 쿼리가 늘지 않는다.
  test "comments tab serialization query count does not grow with items" do
    authors = [ @jane, users(:john), users(:admin), users(:minimal_user) ]
    reply = ->(author) {
      parent = Post.create!(body: "원글", user: author)
      Post.create!(body: "답글", user: @owner, parent:, post_type: :comment)
    }
    authors.first(2).each(&reply)
    serialization_queries(:comments) # 첫 호출에만 나가는 조회를 덜어 낸다.
    two = serialization_queries(:comments)
    authors.last(2).each(&reply)

    assert_equal two, serialization_queries(:comments)
  end

  def serialization_queries(tab)
    count = 0
    counter = ->(*, payload) { count += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) || payload[:cached] }
    ActiveRecord::Base.uncached do
      ActiveSupport::Notifications.subscribed(counter, "sql.active_record") do
        PostSerializer.new(page(tab).items, params: { liked_ids: [], boosted_ids: [], viewer: nil }).serializable_hash
      end
    end
    count
  end

  test "resolve keeps pair order and skips discarded articles and invisible posts" do
    post = Post.create!(body: "글", user: @jane)
    draft = Post.create!(body: "초안", user: @jane, status: :draft)
    discarded = articles(:youtube_ruby_talk).tap(&:discard)

    pairs = [ [ "Post", post.id ], [ "Article", discarded.id ], [ "Post", draft.id ], [ "Article", @article.id ] ]

    assert_equal [ post, @article ], ProfileActivity.resolve(pairs)
    assert_equal [], ProfileActivity.resolve([])
  end

  test "same timestamp posts split cleanly across offset pages by id desc" do
    same_time = Time.current.change(usec: 0)
    created = 16.times.map { |i| Post.create!(body: "동시 글 #{i}", user: @owner, created_at: same_time) }
    pagy_for = ->(page_no) {
      ->(rel) {
        pagy = Pagy::Offset.new(count: rel.count, page: page_no, limit: 15)
        [ pagy, rel.offset(pagy.offset).limit(pagy.limit).to_a ]
      }
    }

    page1 = ProfileActivity.page(user: @owner, tab: :posts, viewer: nil, pagy: pagy_for.call(1)).items.map(&:id)
    page2 = ProfileActivity.page(user: @owner, tab: :posts, viewer: nil, pagy: pagy_for.call(2)).items.map(&:id)

    assert_equal 15, page1.size
    assert_equal 1, page2.size
    assert_empty(page1 & page2)
    assert_equal created.map(&:id).sort.reverse, page1 + page2
  end

  test "same timestamp likes split cleanly across offset pages by id desc" do
    same_time = Time.current.change(usec: 0)
    actor = @owner.fedipub_actor
    liked_posts = 16.times.map do |i|
      post = Post.create!(body: "좋아요 대상 #{i}", user: @jane)
      Like.create!(actor:, likeable: post, created_at: same_time)
      post
    end
    pagy_for = ->(page_no) {
      ->(rel) {
        pagy = Pagy::Offset.new(count: rel.count, page: page_no, limit: 15)
        [ pagy, rel.offset(pagy.offset).limit(pagy.limit).to_a ]
      }
    }

    page1 = ProfileActivity.page(user: @owner, tab: :likes, viewer: @owner, pagy: pagy_for.call(1)).items.map(&:id)
    page2 = ProfileActivity.page(user: @owner, tab: :likes, viewer: @owner, pagy: pagy_for.call(2)).items.map(&:id)

    assert_equal 15, page1.size
    assert_equal 1, page2.size
    assert_empty(page1 & page2)
    assert_equal liked_posts.map(&:id).reverse, page1 + page2
  end
end
