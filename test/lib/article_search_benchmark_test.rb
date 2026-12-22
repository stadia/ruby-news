# frozen_string_literal: true

require "tmpdir"
require "test_helper"
require_relative "../../script/article_search_benchmark_support"

class ArticleSearchBenchmarkTest < ActiveSupport::TestCase
  test "긴 합성 본문은 결정적이며 단어 내부 일치와 바이그램 후보 노이즈를 구분한다" do
    connection = Article.connection
    sql = <<~SQL
      SELECT i, body, char_length(body) AS length,
        to_tsvector('english', body) @@ websearch_to_tsquery('english', 'rspec') AS rspec_fts,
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

  test "실행 계획에서 시간과 버퍼를 요약한다" do
    plan = [ { "Execution Time" => 30.0, "Plan" => { "Node Type" => "Aggregate", "Shared Hit Blocks" => 100 } } ]

    assert_equal({ execution_ms: 30.0, shared_hit_blocks: 100, shared_read_blocks: 0, temp_written_blocks: 0 },
                 ArticleSearchBenchmark::Plans.summary(plan))
  end
end
