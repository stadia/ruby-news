# frozen_string_literal: true

require "test_helper"

class HomeFeedTest < ActiveSupport::TestCase
  setup do
    # 픽스처 기사가 선정에 섞이지 않도록 모두 홈 대상에서 뺀다.
    Article.update_all(is_related: false)
    @seq = 0
  end

  test "featured는 48시간 안에서 반응 있는 기사를 먼저 3개 고른다" do
    top = article!(likers_count: 3)
    boosted = article!(likers_count: 1, boosters_count: 5)
    commented = article!(likers_count: 1, posts_count: 5)
    article!(posts_count: 1)

    assert_equal [ top, boosted, commented ], HomeFeed.featured
  end

  test "featured는 반응 기사가 모자라면 48시간 안의 최신 기사로 채운다" do
    reacted = article!(likers_count: 1, published_at: 40.hours.ago)
    newest = article!(published_at: 1.hour.ago)
    newer = article!(published_at: 2.hours.ago)
    article!(published_at: 3.hours.ago)

    assert_equal [ reacted, newest, newer ], HomeFeed.featured
  end

  test "featured는 48시간보다 오래된 기사를 고르지 않는다" do
    article!(likers_count: 9, created_at: 49.hours.ago)
    fresh = article!

    assert_equal [ fresh ], HomeFeed.featured
  end

  test "featured와 latest는 TOAST 컬럼을 읽지 않는다" do
    article!(likers_count: 1)
    article!(created_at: 3.days.ago)

    (HomeFeed.featured + HomeFeed.latest(excluding: [])).each do |article|
      %i[body summary_body embedding].each { |column| assert_not article.has_attribute?(column), column }
    end
  end

  test "latest는 24시간 기사가 9개 미만이면 최신 9개를 낸다" do
    recent = Array.new(3) { |i| article!(published_at: (i + 1).hours.ago) }
    older = Array.new(8) { |i| article!(created_at: (3 + i).days.ago, published_at: (3 + i).days.ago) }

    assert_equal recent + older.first(6), HomeFeed.latest(excluding: [])
  end

  test "latest는 24시간 기사가 9개 이상이면 24시간 전체를 낸다" do
    recent = Array.new(10) { |i| article!(published_at: (i + 1).hours.ago) }
    article!(created_at: 3.days.ago)

    assert_equal recent, HomeFeed.latest(excluding: [])
  end

  test "latest는 created_at으로 고른 뒤 published_at 내림차순으로 정렬한다" do
    early_created_late_published = article!(created_at: 5.hours.ago, published_at: 1.hour.ago)
    late_created_early_published = article!(created_at: 1.hour.ago, published_at: 5.hours.ago)

    assert_equal [ early_created_late_published, late_created_early_published ], HomeFeed.latest(excluding: [])
  end

  test "featured와 latest는 시각이 동률이면 id 내림차순으로 결정적 정렬한다" do
    same_time = 2.hours.ago.change(usec: 0)
    older_id = article!(created_at: same_time, published_at: same_time)
    newer_id = article!(created_at: same_time, published_at: same_time)

    assert_equal [ newer_id, older_id ], HomeFeed.featured
    assert_equal [ newer_id, older_id ], HomeFeed.latest(excluding: [])
  end

  test "latest는 개수를 셀 때 excluding을 뺀다" do
    featured = Array.new(3) { article! }
    rest = Array.new(6) { article! }
    older = article!(created_at: 3.days.ago)

    # excluding을 빼고 세면 24시간 기사가 6개라 최신 9개 규칙이 적용되어 older도 포함된다.
    assert_equal rest.size + 1, HomeFeed.latest(excluding: featured.map(&:id)).size
    assert_includes HomeFeed.latest(excluding: featured.map(&:id)), older
    assert_empty HomeFeed.latest(excluding: featured.map(&:id)) & featured
  end

  test "recent_comments는 삭제되지 않은 기사의 댓글 최신 10개다" do
    article = articles(:ruby_article)
    Post.comments.update_all(created_at: 1.year.ago)
    comments = Array.new(11) do |i|
      ArticleComments.create(article, user: users(:john), body: "댓글 #{i}", parent_id: nil)
        .tap { it.update_columns(created_at: (i + 1).minutes.ago) }
    end
    posts(:root_post).update_columns(
      post_type: Post.post_types[:comment], article_id: articles(:deleted_article).id,
      status: Post.statuses[:published], created_at: Time.current
    )

    assert_equal comments.first(10), HomeFeed.recent_comments
  end

  private

  def article!(published_at: Time.current, created_at: Time.current, **counts)
    @seq += 1
    slug = "home-feed-#{@seq}"
    article = Article.new(
      title: slug, title_ko: slug, url: "https://example.com/#{slug}", origin_url: "https://example.com/#{slug}",
      host: "example.com", slug:, published_at:, is_related: true, summary_key: [ "요약" ],
      user: users(:john), site: sites(:ruby_weekly)
    )
    article.stub(:generate_metadata, nil) { article.save! }
    article.update_columns(created_at:, **counts)
    article
  end
end
