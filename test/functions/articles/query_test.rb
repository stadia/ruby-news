# frozen_string_literal: true

require "test_helper"

class Articles::QueryTest < ActiveSupport::TestCase
  test "search branch returns articles in hybrid rank order" do
    a = articles(:ruby_article)
    b = articles(:korean_content_article)
    Articles::HybridSearch.stub(:run, [ b.id, a.id ]) do
      result = Articles::Query.index_html("Ruby")

      assert_equal [ b.id, a.id ], result.map(&:id)
    end
  end

  test "search branch with empty hybrid result is an empty relation" do
    Articles::HybridSearch.stub(:run, []) do
      assert_empty Articles::Query.index_html("nope").to_a
    end
  end

  test "index_json excludes the recent related articles shown on home, like index_html" do
    old = articles(:ruby_article)
    old.update_columns(created_at: 3.days.ago)
    now = Time.current
    Article.insert_all!(Array.new(10) do |i|
      url = "https://recent.example/articles/#{i}"
      { title: "최근 글 #{i}", title_ko: "최근 기사 #{i}", url:, origin_url: url, host: "recent.example", slug: "recent-article-#{i}",
        published_at: now - i.minutes, is_related: true, user_id: old.user_id, created_at: now - i.minutes, updated_at: now }
    end)

    json_ids = Articles::Query.index_json.pluck(:id)

    assert_includes json_ids, old.id
    assert_empty json_ids & Article.where(host: "recent.example").ids
    assert_equal Articles::Query.index_html(nil).pluck(:id).sort, json_ids.sort
  end

  test "index_json falls back to excluding the latest 9 related articles when fewer than 9 are within 24 hours" do
    base_user_id = articles(:ruby_article).user_id
    Article.where(is_related: true).update_all(created_at: 30.days.ago)
    now = Time.current
    # 24시간 이내 2건 + 48시간 이전 8건 = 총 10건 생성 → 최근 9건만 제외되고 가장 오래된 1건(+기존 fixture)은 남는다.
    rows = Array.new(10) do |i|
      url = "https://fallback.example/articles/#{i}"
      created_at = i < 2 ? now - i.hours : now - (2 + i).days
      { title: "폴백 글 #{i}", title_ko: "폴백 기사 #{i}", url:, origin_url: url, host: "fallback.example", slug: "fallback-article-#{i}",
        published_at: created_at, is_related: true, user_id: base_user_id, created_at:, updated_at: now }
    end
    Article.insert_all!(rows)

    excluded_slugs = (0..8).map { |i| "fallback-article-#{i}" }
    kept_slug = "fallback-article-9"
    json_slugs = Articles::Query.index_json.pluck(:slug)

    assert_empty json_slugs & excluded_slugs
    assert_includes json_slugs, kept_slug
    assert_equal Articles::Query.index_html(nil).pluck(:id).sort, Articles::Query.index_json.pluck(:id).sort
  end

  test "non-search branch is ordered by published_at desc" do
    result = Articles::Query.index_html(nil).to_a
    published = result.map(&:published_at).compact

    assert_equal published.sort.reverse, published
  end
end
