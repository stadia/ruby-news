# frozen_string_literal: true

require "test_helper"

class Articles::SearchTest < ActiveSupport::TestCase
  # ── cosine_similarity ──────────────────────────────────────────

  test "identical vectors have similarity 1.0" do
    assert_in_delta 1.0, Articles::Search.cosine_similarity([ 1.0, 2.0, 3.0 ], [ 1.0, 2.0, 3.0 ]), 1e-9
  end

  test "orthogonal vectors have similarity 0.0" do
    assert_in_delta 0.0, Articles::Search.cosine_similarity([ 1.0, 0.0 ], [ 0.0, 1.0 ]), 1e-9
  end

  test "opposite vectors have similarity -1.0" do
    assert_in_delta(-1.0, Articles::Search.cosine_similarity([ 1.0, 0.0 ], [ -1.0, 0.0 ]), 1e-9)
  end

  test "zero vector yields 0.0 without raising" do
    assert_in_delta(0.0, Articles::Search.cosine_similarity([ 0.0, 0.0 ], [ 1.0, 2.0 ]))
  end

  test "nil or empty input yields 0.0" do
    assert_in_delta(0.0, Articles::Search.cosine_similarity(nil, [ 1.0 ]))
    assert_in_delta(0.0, Articles::Search.cosine_similarity([], []))
  end

  test "size mismatch yields 0.0" do
    assert_in_delta(0.0, Articles::Search.cosine_similarity([ 1.0, 2.0 ], [ 1.0 ]))
  end

  # ── fuse ───────────────────────────────────────────────────────

  test "single list preserves order" do
    assert_equal [ 10, 20, 30 ], Articles::Search.fuse([ [ 10, 20, 30 ] ])
  end

  test "id appearing high in both lists ranks first" do
    list_a = [ 2, 1, 3 ]
    list_b = [ 2, 3, 1 ]
    # id 2 is rank-0 in both lists -> highest RRF score -> first
    assert_equal 2, Articles::Search.fuse([ list_a, list_b ]).first
  end

  test "deduplicates ids across lists" do
    result = Articles::Search.fuse([ [ 1, 2 ], [ 2, 1 ] ])

    assert_equal [ 1, 2 ].sort, result.sort
    assert_equal 2, result.size
  end

  test "ignores empty lists" do
    assert_equal [ 5, 6 ], Articles::Search.fuse([ [ 5, 6 ], [] ])
  end

  test "returns empty for no input" do
    assert_equal [], Articles::Search.fuse([])
    assert_equal [], Articles::Search.fuse([ [], [] ])
  end

  test "k parameter changes weighting toward larger k flattening" do
    result = Articles::Search.fuse([ [ 1, 2 ], [ 2, 3 ] ], k: 1_000_000)

    assert_includes result, 1
    assert_includes result, 2
    assert_includes result, 3
  end

  # ── rerank ─────────────────────────────────────────────────────

  # query ~ [1,0]. Candidates: a,b nearly identical (high relevance, low diversity),
  # c orthogonal (lower relevance, high diversity).
  def candidates
    [
      { id: :a, vector: [ 1.0, 0.0 ] },
      { id: :b, vector: [ 0.99, 0.01 ] },
      { id: :c, vector: [ 0.0, 1.0 ] }
    ]
  end

  test "first pick is the most relevant to the query" do
    result = Articles::Search.rerank(
      query_vector: [ 1.0, 0.0 ], candidates: candidates, lambda: 0.7, limit: 3
    )

    assert_equal :a, result.first
  end

  test "diversity beats a near-duplicate for the second slot" do
    # With lambda 0.5, after picking :a, :c (diverse) should beat :b (near-dup of :a)
    result = Articles::Search.rerank(
      query_vector: [ 1.0, 0.0 ], candidates: candidates, lambda: 0.5, limit: 2
    )

    assert_equal [ :a, :c ], result
  end

  test "returns all candidates when limit exceeds candidate count" do
    result = Articles::Search.rerank(
      query_vector: [ 1.0, 0.0 ], candidates: candidates, lambda: 0.7, limit: 10
    )

    assert_equal 3, result.size
    assert_equal [ :a, :b, :c ].sort, result.sort
  end

  test "empty candidates returns empty" do
    assert_equal [], Articles::Search.rerank(
      query_vector: [ 1.0, 0.0 ], candidates: [], lambda: 0.7, limit: 5
    )
  end

  # 리팩터링 전 구현으로 얻은 순위를 고정한다. id 16은 id 10과 같은 벡터라 동률 처리(먼저 온 후보 우선)도 확인한다.
  {
    0.0 => [ 10, 14, 3, 12, 7, 6, 13, 4, 15, 8 ],
    0.3 => [ 10, 13, 15, 7, 3, 11, 2, 12, 5, 9 ],
    0.7 => [ 10, 2, 16, 11, 3, 5, 9, 13, 7, 6 ],
    1.0 => [ 10, 16, 2, 11, 5, 3, 9, 13, 6, 7 ]
  }.each do |lambda, expected|
    test "lambda #{lambda}의 재순위 결과가 고정된 순위와 같다" do
      rng = Random.new(1262)
      query = Array.new(8) { rng.rand(-1.0..1.0) }
      candidates = (1..15).map { |i| { id: i, vector: Array.new(8) { rng.rand(-1.0..1.0) } } }
      candidates << { id: 16, vector: candidates[9][:vector].dup }

      assert_equal expected, Articles::Search.rerank(query_vector: query, candidates:, lambda:, limit: 10)
    end
  end

  # MMR 점수가 같으면 선택된 후보와 덜 비슷한(패널티가 낮은) 후보를 먼저 고른다.
  # b와 c는 쿼리 유사도가 같고, a와의 유사도는 b가 더 크다.
  test "MMR 점수가 같으면 다양성 패널티가 낮은 후보가 먼저다" do
    result = Articles::Search.rerank(
      query_vector: [ 1.0, 0.0, 0.0 ],
      candidates: [ { id: :a, vector: [ 2.0, 1.0, 0.0 ] }, { id: :b, vector: [ 1.0, 1.0, 0.0 ] }, { id: :c, vector: [ 1.0, -1.0, 0.0 ] } ],
      lambda: 1.0, limit: 3
    )

    assert_equal %i[a c b], result
  end

  test "정수 lambda와 영벡터 후보도 처리한다" do
    result = Articles::Search.rerank(
      query_vector: [ 1.0, 0.0 ],
      candidates: [ { id: :a, vector: [ 1.0, 0.0 ] }, { id: :z, vector: [ 0.0, 0.0 ] }, { id: :c, vector: [ 0.0, 1.0 ] } ],
      lambda: 1, limit: 3
    )

    assert_equal %i[a z c], result
  end

  # ── index_html ──────────────────────────────────────────────────
  test "일반 검색은 전체 건수와 해당 페이지를 같은 후보 쿼리에서 읽는다" do
    queries = []
    capture = ->(event) { queries << event.payload[:sql] if event.payload[:sql].include?("search_sources") }
    result = Articles::HybridSearch.stub(:semantic_ids, []) do
      ActiveSupport::Notifications.subscribed(capture, "sql.active_record") do
        Articles::Search.index_html(search: "Ruby", page: "1")
      end
    end

    assert_equal 1, queries.size
    assert_includes result.articles.map(&:id), articles(:ruby_article).id
    assert_equal result.articles.size, result.pagy.count
    assert_equal Pagy::OPTIONS[:limit], result.pagy.limit
  end

  test "페이지 범위를 넘으면 목록은 비어도 실제 건수와 페이지 수를 돌려준다" do
    result = Articles::HybridSearch.stub(:semantic_ids, []) do
      Articles::Search.index_html(search: "Ruby", page: "999")
    end

    assert_empty result.articles
    assert_predicate result.pagy.count, :positive?
    assert_equal 1, result.pagy.pages
    assert_empty result.suggestions
  end

  test "index_html returns an IndexResult with empty suggestions when search is nil" do
    result = Articles::Query.stub(:index_html, Article.none) { Articles::Search.index_html(search: nil, page: nil) }

    assert_instance_of Articles::Search::IndexResult, result
    assert_equal 0, result.pagy.count
    assert_equal [], result.articles
    assert_equal [], result.suggestions
  end

  test "index_html fills suggestions from suggest when articles empty and search present" do
    suggest_calls = []
    Articles::Search.stub(:suggest, ->(query, **) {
      suggest_calls << query
      [ "루비", "ruby on rails" ]
    }) do
      result = Articles::Query.stub(:index_html, Article.none) { Articles::Search.index_html(search: "루비", page: 1) }

      assert_equal [ "루비" ], suggest_calls
      assert_equal [ "루비", "ruby on rails" ], result.suggestions
      assert_equal [], result.articles
    end
  end

  test "index_html skips suggest when articles present" do
    article = articles(:ruby_article)
    suggest_calls = []
    Articles::Search.stub(:suggest, ->(*) {
      suggest_calls << :called
      []
    }) do
      result = Articles::Query.stub(:index_html, Article.where(id: article.id).without_toast) do
        Articles::Search.index_html(search: "ruby", page: 1)
      end

      assert_equal [], suggest_calls
      assert_equal [], result.suggestions
      assert_equal [ article ], result.articles
    end
  end

  # ── suggest ─────────────────────────────────────────────────────

  test "suggest returns empty array for blank query" do
    assert_equal [], Articles::Search.suggest("")
    assert_equal [], Articles::Search.suggest("   ")
    assert_equal [], Articles::Search.suggest(nil)
  end

  test "suggest returns array of strings" do
    result = Articles::Search.suggest("Ruby")

    assert_kind_of Array, result
  end

  test "suggest respects limit parameter by returning at most limit results" do
    result = Articles::Search.suggest("Ruby", limit: 2)

    assert_operator result.size, :<=, 2
  end

  test "suggest returns unique titles without duplicates" do
    result = Articles::Search.suggest("Ruby")

    assert_equal result.uniq, result
  end
end
