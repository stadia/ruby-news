# frozen_string_literal: true

require "tmpdir"
require "test_helper"
require_relative "../../script/article_search_benchmark_support"

class ArticleSearchBenchmarkTest < ActiveSupport::TestCase
  test "긴 합성 본문은 결정적이며 단어 내부 일치와 바이그램 후보 노이즈를 구분한다" do
    connection = Article.connection
    sql = <<~SQL
      SELECT i, body, char_length(body) AS length,
        to_tsvector('korean', body) @@ websearch_to_tsquery('korean', 'rspec') AS rspec_fts,
        lower(body) LIKE '%rspec%' AS rspec_like,
        lower(body) LIKE '%kamal%' AS kamal_like
      FROM (SELECT i, #{ArticleSearchBenchmark::Corpus.body_sql} AS body
            FROM generate_series(1, 20) i) bodies ORDER BY i
    SQL
    rows = connection.select_all(sql).to_a

    assert_equal rows, connection.select_all(sql).to_a
    assert_equal 20, rows.map { |row| row.fetch("body") }.uniq.size
    assert rows.all? { |row| row.fetch("length").between?(15_862, 25_862) }
    assert_equal [ 10, 20 ], rows.select { |row| row.fetch("rspec_fts") }.map { |row| row.fetch("i") }
    assert_equal [ 1, 10, 11, 20 ], rows.select { |row| row.fetch("rspec_like") }.map { |row| row.fetch("i") }
    assert_equal [ 20 ], rows.select { |row| row.fetch("kamal_like") }.map { |row| row.fetch("i") }
    body = rows.first.fetch("body").downcase

    %w[ka am ma al].each { |bigram| assert_includes body, bigram }

    refute_includes body, "kamal"
  end

  test "독립 조건 probe는 PostgreSQL에서 실제 LIKE 추가분과 계획을 기록한다" do
    connection = Article.connection
    ids = Article.limit(2).pluck(:id)
    term = "benchmarkneedle"
    [ term, "prefix#{term}suffix" ].zip(ids).each do |content, id|
      value = connection.quote(content)
      connection.execute(<<~SQL)
        INSERT INTO pg_search_documents (searchable_id, searchable_type, content, tsvector_content_tsearch, created_at, updated_at)
        VALUES (#{id}, 'Article', #{value}, to_tsvector('korean', #{value}), now(), now())
      SQL
    end

    Dir.mktmpdir do |dir|
      output = Pathname.new(dir)
      result = ArticleSearchBenchmark::PredicateProbe.measure(connection, term, samples: 1, output:)

      assert_equal 1, result.fetch(:fts).fetch(:count)
      assert_equal 2, result.fetch(:like).fetch(:count)
      assert_equal 1, result.fetch(:like_only)
      assert_equal 0, result.fetch(:fts_only)
      %i[fts like].each do |mode|
        assert_equal 2, result.fetch(mode).fetch(:ms).size
        assert JSON.parse(output.join("predicate-#{term}-#{mode}-plan.json").read).first.key?("Plan")
      end
    end
  end

  test "기존 벤치마크 산출물을 다음 실행에 재사용하지 않는다" do
    Dir.mktmpdir do |dir|
      output = Pathname.new(dir).join("results")
      ArticleSearchBenchmark::RunSetup.create_output!(output)
      previous = output.join("common.json")
      previous.write("previous run")

      assert_raises(SystemExit) { capture_io { ArticleSearchBenchmark::RunSetup.create_output!(output) } }
      assert_equal "previous run", previous.read
    end
  end

  test "p50과 p95는 정렬된 표본의 nearest rank를 사용한다" do
    assert_equal [ 10, 19 ], ArticleSearchBenchmark::Measurements.percentiles((1..20).to_a.reverse)
    assert_equal [ 1.23, 1.23 ], ArticleSearchBenchmark::Measurements.percentiles([ 1.234 ])
  end

  test "실행 계획에서 문서 Bitmap Heap Scan과 하위 인덱스 후보를 수집한다" do
    scan = {
      "Node Type" => "Bitmap Heap Scan", "Relation Name" => "pg_search_documents",
      "Actual Loops" => 2, "Actual Rows" => 20, "Actual Total Time" => 12.5,
      "Rows Removed by Index Recheck" => 50, "Exact Heap Blocks" => 10, "Lossy Heap Blocks" => 3,
      "Shared Hit Blocks" => 100, "Shared Read Blocks" => 4,
      "Plans" => [ { "Node Type" => "Bitmap Index Scan", "Index Name" => "bigm",
                     "Actual Rows" => 70, "Actual Loops" => 2 } ]
    }
    plan = [ { "Execution Time" => 30.0, "Plan" => { "Node Type" => "Aggregate", "Plans" => [ scan ] } } ]

    summary = ArticleSearchBenchmark::Plans.summary(plan)

    assert_in_delta 30.0, summary.fetch(:execution_ms)
    heap = summary.fetch(:document_heap_scans).sole

    assert_in_delta 25.0, heap.fetch(:inclusive_ms)
    assert_equal 100, heap.fetch(:rows_removed_by_index_recheck)
    assert_equal 10, heap.fetch(:exact_heap_blocks)
    assert_equal 3, heap.fetch(:lossy_heap_blocks)
    assert_equal 100, heap.fetch(:shared_hit_blocks)
    assert_equal 4, heap.fetch(:shared_read_blocks)
    assert_equal 140, heap.fetch(:bitmap_indexes).sole.fetch(:candidate_rows)
  end

  test "Bitmap Heap Scan이 없는 실행 계획을 0ms로 오해하지 않는다" do
    plan = [ { "Execution Time" => 10, "Plan" => { "Node Type" => "Seq Scan", "Relation Name" => "pg_search_documents" } } ]

    assert_empty ArticleSearchBenchmark::Plans.summary(plan).fetch(:document_heap_scans)
  end
end
