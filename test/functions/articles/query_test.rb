# frozen_string_literal: true

require "test_helper"

class Articles::QueryTest < ActiveSupport::TestCase
  include SearchCorpusPadding

  test "1~6개 개념은 전체 일치를 먼저 노출하고 중복 별칭을 한 번만 센다" do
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
      # 일부 일치 자격은 IDF 합으로 정하므로(search_ranking_test) 여기서는 전체 일치와 별칭 중복만 본다.
      6.times do |index|
        term = words.first(index + 1).join(" ")
        result = Articles::Query.index_html(term).pluck(:id)

        assert_equal ids.drop(index).sort, result.first(ids.size - index).sort, term
        assert_equal result, Articles::Query.index_html("Solid Cable #{term}").pluck(:id)
      end
    end
  end

  test "명시적 연산자는 가나가 없는 질의에서만 임베딩을 건너뛰고 엄격한 검색을 쓴다" do
    PgSearch::Document.delete_all
    a, b = articles(:ruby_article), articles(:korean_content_article)
    PgSearch::Document.create!(searchable: a, content: "alpha beta")
    PgSearch::Document.create!(searchable: b, content: "alpha gamma beta")
    PgSearch::Document.update_all("tsvector_content_tsearch = to_tsvector('korean', content)")

    RubyLLM.stub(:embed, ->(*) { flunk "연산자가 있는 비가나 질의는 벡터 검색 금지" }) do
      [ '"alpha beta"', "alpha -gamma", '"alpha beta" OR absentprobe' ].each do |term|
        assert_equal [ a.id ], Articles::Query.index_html(term).pluck(:id), term
      end
    end

    # 가나가 포함된 질의는 명시적 문법이 아니므로 단계 검색 경로를 탄다(Query와 Searchable 판별 일치).
    assert_not Articles::Searchable.explicit_syntax?("ブラウザ OR インタラクション")
    PgSearch::Document.create!(searchable: a, content: "ブラウザのテスト")
    PgSearch::Document.update_all("tsvector_content_tsearch = to_tsvector('korean', content)")
    # 공개 기사가 몇 건뿐이면 df=1인 ブラウザ도 최소 정보량 ln(5)에 못 미친다(#1369).
    pad_search_corpus

    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [ b.id ])) do
      assert_equal [ a.id, b.id ], Articles::Query.index_html("ブラウザ OR インタラクション").pluck(:id)
    end
  end

  test "질의 전체 태그 일치(concept 0)·일부 단계 점수 정렬·분산 문서와 중복 제거를 지킨다" do
    PgSearch::Document.delete_all
    full_tag = articles(:ruby_article)
    partial_high = articles(:similar_article)
    partial_low = articles(:korean_content_article)
    split_docs = articles(:site_only_article)
    semantic_only = articles(:youtube_ruby_talk)
    [ full_tag, partial_high, partial_low, split_docs, semantic_only ].each do |article|
      article.update_columns(title_ko: "공개", deleted_at: nil)
    end
    # full_tag는 문서 없이 질의 전체 태그("AlphaProbe BetaProbe")만으로 전체 일치(concept 0, 180점)다.
    full_tag.tags << ActsAsTaggableOn::Tag.create!(name: "AlphaProbe BetaProbe")
    # split_docs는 서로 다른 두 문서에 각 개념이 흩어져 있어도 기사 단위로 전체 일치하고, 태그가 겹쳐도 한 건(105점)이다.
    PgSearch::Document.insert_all!([
      { searchable_type: "Article", searchable_id: split_docs.id, content: "AlphaProbe" },
      { searchable_type: "Article", searchable_id: split_docs.id, content: "BetaProbe" },
      # partial_high가 오래됐지만 제목 일치(80점)로 본문만 일치한 partial_low(15점)를 앞선다.
      { searchable_type: "Article", searchable_id: partial_high.id, content: "BetaProbe" },
      { searchable_type: "Article", searchable_id: partial_low.id, content: "BetaProbe BetaProbe BetaProbe" }
    ])
    # 일부 일치는 드문 쪽(IDF 합 절반 이상) 개념만 맞아도 된다(#1369). AlphaProbe를 흔하게 두고 N을 채운다.
    pad_search_corpus.rows.flatten.first(4).each do |id|
      PgSearch::Document.create!(searchable_type: "Article", searchable_id: id, content: "AlphaProbe")
    end
    split_docs.tags << ActsAsTaggableOn::Tag.create!(name: "AlphaProbe")
    PgSearch::Document.update_all("tsvector_content_tsearch = to_tsvector('korean', content)")
    full_tag.update_columns(published_at: 4.days.ago)
    split_docs.update_columns(published_at: 3.days.ago)
    partial_high.update_columns(title: "BetaProbe 가이드", published_at: 2.days.ago)
    partial_low.update_columns(title: "다른 제목", published_at: 1.day.ago)

    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [ semantic_only.id ])) do
      # 전각·연속 공백이 섞여도 concept 0 태그가 정규화되어 전체 일치로 잡힌다.
      ids = Articles::Query.index_html("AlphaProbe　 BetaProbe").pluck(:id)

      assert_equal 5, ids.size
      assert_equal [ full_tag.id, split_docs.id ], ids.first(2)
      assert_equal [ partial_high.id, partial_low.id, semantic_only.id ], ids.drop(2)
    end
  end

  test "벡터에만 있는 기사는 유사도 순서를 유지한다" do
    a = articles(:ruby_article)
    b = articles(:korean_content_article)
    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [ b.id, a.id ])) do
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
    # 일부 일치(term만 맞음)가 IDF 합 절반과 ln(5)를 넘도록 ExtraProbe를 term보다 흔하게 두고 N을 채운다(#1369).
    # ExtraProbe만 맞은 채움 기사는 IDF 합 절반에 못 미쳐 결과에 들지 않는다.
    pad_search_corpus(50).rows.flatten.first(15).each do |id|
      PgSearch::Document.create!(searchable_type: "Article", searchable_id: id, content: "ExtraProbe")
    end
    PgSearch::Document.where(content: "ExtraProbe").update_all("tsvector_content_tsearch = to_tsvector('korean', content)")
    query = "#{term} ExtraProbe"
    keywords = [ full_id, *fts_ids.drop(1).sort.reverse ]

    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [ vector_only_id, fts_ids[1], full_id ])) do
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

  test "search branch with no matching articles is an empty relation" do
    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [])) do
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
