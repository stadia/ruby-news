# frozen_string_literal: true

require "test_helper"
require "tmpdir"
require_relative "../../script/article_search_production_eval"

class ArticleSearchProductionEvalTest < ActiveSupport::TestCase
  test "각 페이지를 세 번 조회하고 빈 페이지의 총건수와 SQL 수를 기록한다" do
    pages = []
    search = lambda do |search:, page:|
      pages << page
      Article.uncached { Article.connection.select_value("SELECT 1", "Eval Probe") }
      Articles::Search::IndexResult.new(pagy: Pagy::Offset.new(count: 286, page:, limit: 15),
                                        articles: Array.new({ 1 => 15, 20 => 1 }.fetch(page, 0)), suggestions: [])
    end
    measurements = ArticleSearchProductionEval.stub(:api_timing?, true) do
      Articles::Search.stub(:index_html, search) { ArticleSearchProductionEval.measure_pages("rails") }
    end

    assert_equal({ 1 => 3, 20 => 3, 100_000 => 3 }, pages.tally)
    assert_equal [ 15, 1, 0 ], measurements.values.pluck(:size)
    assert_equal [ 286 ] * 3, measurements.values.pluck(:total)
    assert_equal [ 1 ] * 3, measurements.values.pluck(:sql)
  end

  test "범위 밖에서 목록이 비어도 실제 총건수가 사라지면 검증에 실패한다" do
    row = { "query" => "ruby", "count" => 1, "pages" => {
      "1" => { "size" => 1, "total" => 1 }, "20" => { "size" => 0, "total" => 1 },
      "100000" => { "size" => 0, "total" => 0 }
    } }

    error = assert_raises(RuntimeError) { ArticleSearchProductionEval::Pages.verify!(row) }
    assert_match(/ruby.*100000/, error.message)
    row["pages"]["100000"]["total"] = 1
    ArticleSearchProductionEval::Pages.verify!(row)
  end

  test "총건수가 맞아도 페이지 목록 크기가 다르면 검증에 실패한다" do
    row = { "query" => "rails", "count" => 286, "pages" => {
      "1" => { "size" => 15, "total" => 286 }, "20" => { "size" => 2, "total" => 286 },
      "100000" => { "size" => 0, "total" => 286 }
    } }

    error = assert_raises(RuntimeError) { ArticleSearchProductionEval::Pages.verify!(row) }
    assert_match(/rails.*20/, error.message)
  end

  test "relation 경로는 첫 페이지만 세 번 조회하고 캐시·스키마·트랜잭션 SQL을 제외한다" do
    calls = 0
    relation = lambda do
      calls += 1
      ActiveSupport::Notifications.instrument("sql.active_record", name: "SCHEMA", sql: "SELECT 1")
      ActiveSupport::Notifications.instrument("sql.active_record", name: "TRANSACTION", sql: "BEGIN")
      ActiveSupport::Notifications.instrument("sql.active_record", name: "Article Load", cached: true, sql: "SELECT 1")
      ActiveSupport::Notifications.instrument("sql.active_record", name: "Article Load", cached: false, sql: "SELECT 1")
      stub_relation = Object.new
      stub_relation.define_singleton_method(:limit) do |_|
        inner = Object.new
        inner.define_singleton_method(:pluck) { |_| [ 1, 2 ] }
        inner
      end
      stub_relation.define_singleton_method(:count) { |_| 2 }
      stub_relation
    end

    measurements = ArticleSearchProductionEval.stub(:api_timing?, false) do
      ArticleSearchProductionEval.measure_pages("ruby", &relation)
    end

    assert_equal [ 1 ], measurements.keys
    assert_equal 6, calls
    assert_equal({ size: 2, total: 2, sql: 2 }, measurements.fetch(1).slice(:size, :total, :sql))
  end

  test "반복 측정 중 목록 크기나 총건수가 바뀌면 예외가 발생한다" do
    totals = [ 10, 10, 11 ]
    error = assert_raises(RuntimeError) do
      ArticleSearchProductionEval::Pages.measure(api: false) { |_page| [ 10, totals.shift ] }
    end

    assert_match(/반복 측정 중 건수 변동.*1페이지/, error.message)
  end

  test "비교 대상 질의가 다르거나 페이지 기록이 없으면 예외 또는 생략 안내를 반환한다" do
    row = lambda do |query, count|
      pages = [ 1, 20, 100_000 ].to_h do |page|
        size = (count - (page - 1) * 15).clamp(0, 15)
        [ page.to_s, { "size" => size, "total" => count, "ms" => 10.0, "sql" => 4 } ]
      end
      { "query" => query, "count" => count, "pages" => pages }
    end

    error = assert_raises(RuntimeError) do
      ArticleSearchProductionEval::Pages.summary([ row.call("rails", 10) ], [ row.call("ruby", 10) ])
    end
    assert_match(/비교 대상 질의가 다릅니다/, error.message)

    without_pages = [ { "query" => "rails", "count" => 10 } ]
    omitted = ArticleSearchProductionEval::Pages.summary(without_pages, [ row.call("rails", 10) ])

    assert_includes omitted.join("\n"), "페이지별 기록이 없어"
  end

  test "compare는 페이지 요약과 기사 수 차이를 출력하고 총건수 검증을 실행한다" do
    build_row = lambda do |query, count, broken_total: nil|
      pages = [ 1, 20, 100_000 ].to_h do |page|
        size = (count - (page - 1) * 15).clamp(0, 15)
        total = page == 100_000 && broken_total ? broken_total : count
        [ page.to_s, { "size" => size, "total" => total, "ms" => 12.5, "sql" => 4 } ]
      end
      { "query" => query, "count" => count, "ms" => 12.5, "title_hits" => 1,
        "tiers" => { "full" => count, "partial" => 0, "semantic" => 0 },
        "nearest_ranks" => [ 1 ], "pages" => pages }
    end

    Dir.mktmpdir do |dir|
      output_dir = Pathname(dir)
      before_data = { meta: { revision: "aaa", articles: 100, measured_at: "2026-12-22T00:00:00Z", timing: "api" },
                      rows: [ build_row.call("rails", 10) ] }
      after_data = { meta: { revision: "bbb", articles: 105, measured_at: "2026-12-22T01:00:00Z", timing: "api" },
                     rows: [ build_row.call("rails", 10) ] }
      output_dir.join("before.json").write(JSON.generate(before_data))
      output_dir.join("after.json").write(JSON.generate(after_data))

      with_eval_paths(output_dir) do
        report = ArticleSearchProductionEval.compare("before", "after")

        assert_includes report, "경고: 비교 대상 기사 수가 다릅니다(100 → 105건)."
        assert_includes report, "1 | 전체 | 1 | 12.5/12.5 · 4 | 12.5/12.5 · 4"

        broken_after = after_data.merge(rows: [ build_row.call("rails", 10, broken_total: 0) ])
        output_dir.join("after.json").write(JSON.generate(broken_after))

        assert_raises(RuntimeError) { ArticleSearchProductionEval.compare("before", "after") }
      end
    end
  end

  test "run은 JSON 저장 전에 페이지 총건수를 검증하고 예외 시에도 임베딩 캐시를 보존한다" do
    Dir.mktmpdir do |dir|
      output_dir = Pathname(dir)
      broken_row = {
        category: "tech", query: "rails", count: 10, ids: [ 1 ], ms: 5.0,
        pages: {
          1 => { ms: 5.0, sql: 4, size: 10, total: 10 },
          20 => { ms: 5.0, sql: 4, size: 0, total: 10 },
          100_000 => { ms: 5.0, sql: 4, size: 0, total: 0 }
        },
        title_hits: 1, tiers: nil, nearest_ranks: nil, nearest: nil, semantic_first_page: nil
      }

      with_eval_paths(output_dir) do
        ArticleSearchProductionEval.stub(:api_timing?, true) do
          ArticleSearchProductionEval.stub(:stub_embeddings, ->(cache) { cache["rails"] = [ 0.1, 0.2 ] }) do
            ArticleSearchProductionEval.stub(:measure, broken_row) do
              with_eval_queries([ [ "tech", "rails", [] ] ]) do
                error = assert_raises(RuntimeError) { ArticleSearchProductionEval.run("broken") }
                assert_match(/rails.*100000/, error.message)
              end
            end
          end
        end
      end

      assert_not output_dir.join("broken.json").exist?
      assert_equal({ "rails" => [ 0.1, 0.2 ] }, JSON.parse(output_dir.join("embeddings.json").read))
    end
  end

  test "20페이지는 질의 순서와 무관하게 양쪽의 결과 유무별로 비교한다" do
    row = lambda do |query, count|
      pages = [ 1, 20, 100_000 ].to_h do |page|
        size = (count - (page - 1) * 15).clamp(0, 15)
        [ page.to_s, { "size" => size, "total" => count, "ms" => count, "sql" => 4 } ]
      end
      { "query" => query, "count" => count, "pages" => pages }
    end
    before = [ row.call("rails", 286), row.call("ruby", 285) ]
    after = [ row.call("ruby", 286), row.call("rails", 285) ]
    summary = ArticleSearchProductionEval::Pages.summary(before, after)

    assert_includes summary, "20 | 결과 → 빈 목록 | 1 | 286/286 · 4 | 285/285 · 4"
    assert_includes summary, "20 | 빈 목록 → 결과 | 1 | 285/285 · 4 | 286/286 · 4"
    assert_includes summary, "1 | 전체 | 2 | 285/286 · 4 | 285/286 · 4"
  end

  test "측정 도중 기사가 폐기돼도 최초 단계와 순위를 유지한다" do
    term = "stackreviewprobe"
    url = "https://example.com/#{term}"
    id = Article.insert!({ title: term, title_ko: term, slug: term, url:, origin_url: url }).rows.first.first
    article = Article.find(id)
    neighbors = Articles::HybridSearch::NO_NEIGHBORS
    discard_during_timing = lambda do |**args|
      article.update_columns(deleted_at: Time.current)
      Articles::Search::IndexResult.new(pagy: Pagy::Offset.new(count: 0, page: args[:page], limit: 15), articles: [], suggestions: [])
    end

    Articles::HybridSearch.stub(:neighbors, neighbors) do
      ArticleSearchProductionEval.stub(:api_timing?, true) do
        Articles::Search.stub(:index_html, discard_during_timing) do
          result = ArticleSearchProductionEval.measure("tech", term, [], {})

          assert_equal [ id ], result.fetch(:ids)
          assert_equal({ concepts: 1, full: 1, partial: 0, semantic: 0 }, result.fetch(:tiers))
          assert_empty result.fetch(:semantic_first_page)
        end
      end
    end
  end

  private

  def with_eval_paths(output_dir)
    original_output = ArticleSearchProductionEval::OUTPUT
    original_embeddings = ArticleSearchProductionEval::EMBEDDINGS
    replace_eval_const(:OUTPUT, output_dir)
    replace_eval_const(:EMBEDDINGS, output_dir.join("embeddings.json"))
    yield
  ensure
    replace_eval_const(:OUTPUT, original_output)
    replace_eval_const(:EMBEDDINGS, original_embeddings)
  end

  def with_eval_queries(queries)
    original_queries = ArticleSearchProductionEval::QUERIES
    replace_eval_const(:QUERIES, queries)
    yield
  ensure
    replace_eval_const(:QUERIES, original_queries)
  end

  def replace_eval_const(name, value)
    ArticleSearchProductionEval.send(:remove_const, name)
    ArticleSearchProductionEval.const_set(name, value)
  end
end
