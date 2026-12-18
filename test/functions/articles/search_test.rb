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

  # ── index_html / page_articles / page_number ────────────────────
  test "일반 검색은 다페이지 후보에서도 전체 건수와 해당 페이지를 후보 쿼리 1회로 읽는다" do
    term = "multipagelimitprobe"
    now = Time.current
    user_id = articles(:ruby_article).user_id
    # limit(15)의 정확히 20배(300건)를 넣어 윈도 집계가 LIMIT 앞에서 전체 건수를 세고 경계 페이지를 지키는지 확인한다.
    ids = Article.insert_all!(Array.new(300) do |i|
      url = "https://search-unit.example/#{i}"
      { title: "Unit #{i}", title_ko: "유닛 #{i}", slug: "search-unit-#{i}", host: "search-unit.example",
        url:, origin_url: url, user_id:, published_at: now - i.minutes, created_at: now, updated_at: now }
    end).rows.flatten
    PgSearch::Document.insert_all!(ids.map { |id| { searchable_type: "Article", searchable_id: id, content: term } })
    PgSearch::Document.where(content: term).update_all("tsvector_content_tsearch = to_tsvector('korean', content)")

    queries = []
    binds = []
    capture = ->(event) {
      if event.payload[:sql].include?("search_sources")
        queries << event.payload[:sql]
        binds << event.payload[:binds]
      end
    }
    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [])) do
      page1 = ActiveSupport::Notifications.subscribed(capture, "sql.active_record") do
        Articles::Search.index_html(search: term, page: "1")
      end

      assert_equal 1, queries.size
      assert_equal [ 15, 300, 20, Pagy::OPTIONS[:limit] ], [ page1.articles.size, page1.pagy.count, page1.pagy.pages, page1.pagy.limit ]

      deep = Articles::Search.index_html(search: term, page: "20")

      assert_equal [ 15, 300, 20 ], [ deep.articles.size, deep.pagy.count, deep.pagy.pages ]
      assert_equal [ ids.first(15), ids.last(15) ], [ page1.articles.map(&:id), deep.articles.map(&:id) ]

      queries.clear
      binds.clear
      overflow = ActiveSupport::Notifications.subscribed(capture, "sql.active_record") do
        Articles::Search.index_html(search: term, page: "21")
      end

      assert_equal [ [], 300, 20, [] ], [ overflow.articles, overflow.pagy.count, overflow.pagy.pages, overflow.suggestions ]
      assert_equal 2, queries.size
      assert_includes queries.first, "COUNT(*) OVER"
      # SQL 문자열에는 정렬용 점수 표현식이 남아 있어도 PostgreSQL 계획에서 제거되어야 한다.
      plan = Article.connection.exec_query("EXPLAIN (VERBOSE, COSTS OFF) #{queries.last}", "EXPLAIN", binds.last).rows.flatten.join("\n")

      assert_not_includes plan, "jsonb_path_query"
      assert_not_includes plan, "to_tsvector("
    end
  end

  test "명시적 websearch 문법 경로도 후보 쿼리 1회로 전체 건수와 페이지를 읽는다" do
    index_search_document(articles(:ruby_article))
    queries = []
    capture = ->(event) { queries << event.payload[:sql] if event.payload[:sql].include?("search_sources") }
    result = ActiveSupport::Notifications.subscribed(capture, "sql.active_record") do
      Articles::Search.index_html(search: "Ruby OR Rails", page: 1)
    end

    assert_equal 1, queries.size
    assert_equal result.articles.size, result.pagy.count
    assert_predicate result.pagy.count, :positive?
  end

  test "페이지 범위를 넘으면 목록은 비어도 1페이지와 같은 실제 건수와 페이지 수를 돌려준다" do
    index_search_document(articles(:ruby_article))
    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [])) do
      first_page = Articles::Search.index_html(search: "Ruby", page: 1)
      overflow = Articles::Search.index_html(search: "Ruby", page: "999")

      assert_empty overflow.articles
      assert_equal first_page.pagy.count, overflow.pagy.count
      assert_equal first_page.pagy.pages, overflow.pagy.pages
      assert_empty overflow.suggestions
    end
  end

  test "실제 결과가 0건인 검색은 범위 밖 페이지에서도 추천 검색어를 채운다" do
    suggest_calls = []
    Articles::Search.stub(:suggest, ->(query, **) {
      suggest_calls << query
      [ "추천 기사" ]
    }) do
      Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [])) do
        result = Articles::Search.index_html(search: "absolutelyunmatchedprobe999", page: "999")

        assert_empty result.articles
        assert_equal 0, result.pagy.count
        assert_equal 1, result.pagy.pages
        assert_equal [ "absolutelyunmatchedprobe999" ], suggest_calls
        assert_equal [ "추천 기사" ], result.suggestions
      end
    end
  end

  test "page_number는 양의 u32 정수만 허용하고 그 밖의 입력은 1로 정규화한다" do
    valid_cases = {
      1 => 1,
      2 => 2,
      "2" => 2,
      "+2" => 2,
      "02" => 2,
      4_294_967_295 => 4_294_967_295,
      "4294967295" => 4_294_967_295
    }
    invalid_cases = [ nil, "", "0", 0, -1, "-1", "abc", "2abc", " 2", "2\n", "4294967296", 4_294_967_296, [ "2" ], { a: 2 } ]

    Articles::Query.stub(:index_html, Article.none) do
      valid_cases.each do |raw, expected|
        assert_equal expected, Articles::Search.index_html(search: nil, page: raw).pagy.page, "raw=#{raw.inspect}"
      end
      invalid_cases.each do |raw|
        assert_equal 1, Articles::Search.index_html(search: nil, page: raw).pagy.page, "raw=#{raw.inspect}"
      end
    end
  end

  test "page_articles는 윈도 집계나 범위 밖 COUNT 없이 해당 페이지 기사만 조회한다" do
    index_search_document(articles(:ruby_article))
    queries = []
    capture = ->(event) { queries << event.payload[:sql] if event.payload[:sql].include?("search_sources") }
    Articles::HybridSearch.stub(:neighbors, Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: [])) do
      articles = ActiveSupport::Notifications.subscribed(capture, "sql.active_record") do
        Articles::Search.page_articles(search: "Ruby", page: "1")
      end

      assert_equal 1, queries.size
      assert_not_includes queries.first, "COUNT(*) OVER"
      assert_includes articles.map(&:id), articles(:ruby_article).id

      queries.clear
      overflow = ActiveSupport::Notifications.subscribed(capture, "sql.active_record") do
        Articles::Search.page_articles(search: "Ruby", page: "999")
      end

      assert_equal 1, queries.size
      assert_empty overflow
    end
  end

  test "빈 relation 스텁에서 search가 nil이면 빈 suggestions의 IndexResult를 반환한다" do
    result = Articles::Query.stub(:index_html, Article.none) { Articles::Search.index_html(search: nil, page: nil) }

    assert_instance_of Articles::Search::IndexResult, result
    assert_equal 0, result.pagy.count
    assert_equal [], result.articles
    assert_equal [], result.suggestions
  end

  test "빈 relation 스텁에서 search가 있으면 suggest 결과를 suggestions에 채운다" do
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

  test "suggest는 오타 검색어에 비슷한 기사 제목을 제안한다" do
    assert_includes Articles::Search.suggest("Ruby 3.4 새로운 기늉"), articles(:ruby_article).title_ko
  end

  test "suggest는 공개 기사에 붙은 태그를 밑줄 대신 공백으로 제안한다" do
    article = articles(:ruby_article)
    article.tag_list.add("turbo_native")
    article.save!

    assert_includes Articles::Search.suggest("turbo nativ"), "turbo native"
  end

  test "suggest는 삭제된 기사의 제목과 비슷하지 않은 검색어를 제안하지 않는다" do
    article = articles(:ruby_article)
    article.discard!

    assert_not_includes Articles::Search.suggest("Ruby 3.4 새로운 기늉"), article.title_ko
    assert_empty Articles::Search.suggest("zzqxv")
  end

  test "suggest는 일본어 화면에서 일본어 제목으로 일치한 기사의 일본어 제목을 제안한다" do
    article = articles(:ruby_article)
    article.update_columns(title_ja: "ジャパニーズタイトルの検索テスト")

    suggestions = I18n.with_locale(:ja) { Articles::Search.suggest("ジャパニーズタイトルの検索テス") }

    assert_includes suggestions, "ジャパニーズタイトルの検索テスト"
  end

  test "suggest는 같은 제목이 상한을 채워도 그다음 고유 후보를 제안한다" do
    insert_suggest_articles(Array.new(5, "중복된 제안 제목입니다") + [ "중복된 제안 제목입니당" ])

    assert_equal [ "중복된 제안 제목입니다", "중복된 제안 제목입니당" ], Articles::Search.suggest("중복된 제안 제목입니다")
  end

  test "suggest는 유사도가 같으면 라벨 순으로 정렬해 상한을 적용한다" do
    labels = %w[바 마 라 다 나 가].map { |suffix| "동점 후보 #{suffix}" }
    insert_suggest_articles(labels)

    assert_equal labels.reverse.first(5), Articles::Search.suggest("동점 후보")
  end

  test "suggest는 쿼리 오류를 보고하고 빈 제안을 돌려준다" do
    error = ActiveRecord::StatementInvalid.new("bigm_similarity does not exist")

    Articles::Search.stub(:ranked_suggestions, ->(*) { raise error }) do
      assert_error_reported(ActiveRecord::StatementInvalid) do
        assert_equal [], Articles::Search.suggest("ruby")
      end
    end
  end

  test "결과가 있으면 suggest를 호출하지 않는다" do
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

  private

  def index_search_document(article)
    article.update_pg_search_document
    PgSearch::Document.where(searchable: article)
                      .update_all("tsvector_content_tsearch = to_tsvector('korean', content)")
  end

  def insert_suggest_articles(titles_ko)
    now = Time.current
    user_id = articles(:ruby_article).user_id
    Article.insert_all!(titles_ko.each_with_index.map do |title_ko, i|
      url = "https://suggest-unit.example/#{i}"
      { title: "Suggest unit #{i}", title_ko:, slug: "suggest-unit-#{i}", host: "suggest-unit.example",
        url:, origin_url: url, user_id:, published_at: now, created_at: now, updated_at: now }
    end)
  end
end
