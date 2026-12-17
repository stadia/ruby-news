# frozen_string_literal: true

require "test_helper"

class Articles::QueryTest < ActiveSupport::TestCase
  test "1~6개 개념은 전체 일치부터 절반 올림까지 노출하고 중복 별칭을 한 번만 센다" do
    words = %w[SolidCable auroraprobe bronzeprobe cometprobe deltaprobe emberprobe]
    PgSearch::Document.delete_all
    ids = [ articles(:ruby_article), articles(:similar_article), articles(:korean_content_article),
            articles(:site_only_article), articles(:youtube_ruby_talk), articles(:unnormalized_url_article) ].map(&:id)
    Article.where(id: ids).update_all(title_ko: "공개", deleted_at: nil)
    ids.each_with_index do |id, index|
      Article.where(id: id).update_all(slug: "tier-#{index}")
      PgSearch::Document.create!(searchable_type: "Article", searchable_id: id, content: words.first(index + 1).join(" "))
    end
    PgSearch::Document.update_all("tsvector_content_tsearch = to_tsvector('korean', content)")

    RubyLLM.stub(:embed, ->(*) { raise StandardError, "offline" }) do
      [ 1, 1, 2, 2, 3, 3 ].each_with_index do |minimum, index|
        term = words.first(index + 1).join(" ")
        result = Articles::Query.index_html(term).pluck(:id)

        assert_equal ids.drop(minimum - 1).sort, result.sort, term
        assert_equal ids.drop(index).sort, result.first(ids.size - index).sort, term
        assert_equal result, Articles::Query.index_html("Solid Cable #{term}").pluck(:id)
      end
    end
  end

  test "명시적 연산자는 임베딩을 호출하거나 일부 일치로 완화하지 않는다" do
    PgSearch::Document.delete_all
    a, b = articles(:ruby_article), articles(:korean_content_article)
    PgSearch::Document.create!(searchable: a, content: "alpha beta")
    PgSearch::Document.create!(searchable: b, content: "alpha gamma beta")
    PgSearch::Document.update_all("tsvector_content_tsearch = to_tsvector('korean', content)")

    RubyLLM.stub(:embed, ->(*) { flunk "연산자가 있는 질의는 벡터 검색 금지" }) do
      [ '"alpha beta"', "alpha -gamma", '"alpha beta" OR absentprobe' ].each do |term|
        assert_equal [ a.id ], Articles::Query.index_html(term).pluck(:id), term
      end
    end
  end

  test "벡터에만 있는 기사는 유사도 순서를 유지한다" do
    a = articles(:ruby_article)
    b = articles(:korean_content_article)
    Articles::HybridSearch.stub(:semantic_ids, [ b.id, a.id ]) do
      result = Articles::Query.index_html("vectoronlyprobe")

      assert_equal [ b.id, a.id ], result.map(&:id)
    end
  end

  test "벡터 전용 후보와 전문 검색의 나머지를 합쳐도 기사는 한 번씩만 나온다" do
    term = "paginationtail"
    vector = articles(:ruby_article)
    tail = articles(:korean_content_article)
    PgSearch::Document.where(searchable: vector).delete_all
    PgSearch::Document.insert_all!(Array.new(2) do
      { searchable_id: tail.id, searchable_type: "Article", content: term }
    end)
    PgSearch::Document.where(content: term).update_all("tsvector_content_tsearch = to_tsvector('korean', content)")

    results = Article.kept.confirmed.tiered_search_for(term, semantic_ids: [ vector.id, tail.id ])

    assert_equal [ tail.id, vector.id ], results.pluck(:id)
    assert_equal 2, results.count(:all)
  end

  test "벡터 풀을 넘는 키워드 결과도 전체·일부·의미 순서로 페이지 경계를 지킨다" do
    pool = Articles::HybridSearch::CANDIDATE_POOL
    term = "poolboundaryprobe"
    now = Time.current
    base_user_id = articles(:ruby_article).user_id
    ids = Article.insert_all!(Array.new(pool + 2) do |i|
      url = "https://pool-boundary.example/articles/#{i}"
      { title: "Boundary #{i}", title_ko: "경계 #{i}", url:, origin_url: url, host: "pool-boundary.example",
        slug: "pool-boundary-#{i}", published_at: now, user_id: base_user_id, created_at: now, updated_at: now }
    end).rows.flatten
    # 첫 기사는 문서 없는 벡터 전용 후보로 두고 나머지(pool + 1건)만 전문 색인한다.
    vector_only_id = ids.first
    fts_ids = ids.drop(1)
    PgSearch::Document.insert_all!(fts_ids.map { |id| { searchable_type: "Article", searchable_id: id, content: term } })
    PgSearch::Document.where(content: term).update_all("tsvector_content_tsearch = to_tsvector('korean', content)")

    full_id = fts_ids.first
    Article.find(full_id).tags << ActsAsTaggableOn::Tag.create!(name: "ExtraProbe")
    query = "#{term} ExtraProbe"
    keywords = [ full_id, *fts_ids.drop(1).sort.reverse ]

    Articles::HybridSearch.stub(:semantic_ids, [ vector_only_id, fts_ids[1], full_id ]) do
      scope = Articles::Query.index_html(query)

      assert_equal pool + 2, scope.count(:all)
      assert_equal keywords + [ vector_only_id ], scope.pluck(:id)
      assert_equal [ keywords.last, vector_only_id ], scope.offset(pool).limit(5).pluck(:id)
    end
    RubyLLM.stub(:embed, ->(*) { raise StandardError, "offline" }) do
      assert_equal keywords, Articles::Query.index_html(query).pluck(:id)
    end
  end

  test "폐기되거나 미확인인 기사는 벡터와 키워드 양쪽에서 제외된다" do
    term = "visibilityprobe"
    kept = articles(:ruby_article)
    discarded = articles(:similar_article)
    unconfirmed = articles(:korean_content_article)
    discarded.update_columns(deleted_at: Time.current)
    unconfirmed.update_columns(title_ko: nil)
    PgSearch::Document.insert_all!([ kept, discarded, unconfirmed ].map do |article|
      { searchable_type: "Article", searchable_id: article.id, content: term }
    end)
    PgSearch::Document.where(content: term).update_all("tsvector_content_tsearch = to_tsvector('korean', content)")

    scope = Article.kept.confirmed.tiered_search_for(term, semantic_ids: [ discarded.id, unconfirmed.id ])

    assert_equal [ kept.id ], scope.pluck(:id)
  end

  test "search branch with empty hybrid result is an empty relation" do
    Articles::HybridSearch.stub(:semantic_ids, []) do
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
