# frozen_string_literal: true

require "test_helper"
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
end
