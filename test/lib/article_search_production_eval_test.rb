# frozen_string_literal: true

require "test_helper"
require_relative "../../script/article_search_production_eval"

class ArticleSearchProductionEvalTest < ActiveSupport::TestCase
  test "측정 도중 기사가 폐기돼도 최초 단계와 순위를 유지한다" do
    term = "stackreviewprobe"
    url = "https://example.com/#{term}"
    id = Article.insert!({ title: term, title_ko: term, slug: term, url:, origin_url: url }).rows.first.first
    article = Article.find(id)
    article.update_pg_search_document
    neighbors = Articles::HybridSearch::NO_NEIGHBORS
    discard_during_timing = ->(page:, **) {
      article.update_columns(deleted_at: Time.current)
      Articles::Search::IndexResult.new(pagy: Pagy::Offset.new(count: 0, page:), articles: [], suggestions: [])
    }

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

  test "페이지 측정은 첫 페이지·깊은 페이지·범위 밖을 분리하고 깊은 페이지가 없는 질의는 제외한다" do
    calls = []
    measure = ->(_query, _relation, page, limit) {
      calls << [ page, limit ]
      { page:, ms: 1.0, sql_count: 2, returned: page == 100_000 ? [ 0, 0, 0 ] : [ limit, limit, limit ] }
    }
    ArticleSearchProductionEval::Pages.stub(:measure_page, measure) do
      pages = ArticleSearchProductionEval::Pages.measure_pages("probe", nil, 300)

      assert_equal %w[first deep overflow], pages.keys
      assert_equal [ 1, 20, 100_000 ], calls.map(&:first)

      calls.clear
      pages = ArticleSearchProductionEval::Pages.measure_pages("probe", nil, 12)

      assert_equal %w[first overflow], pages.keys
      assert_equal [ 1, 100_000 ], calls.map(&:first)
    end
  end

  test "페이지 비교는 양쪽에서 같은 페이지를 측정한 질의만 집계한다" do
    row = ->(query, first, deep) {
      pages = { "first" => { "page" => 1, "ms" => first, "sql_count" => 3 } }
      pages["deep"] = { "page" => 20, "ms" => deep, "sql_count" => 3 } if deep
      { "query" => query, "page_timings" => pages }
    }
    before = { meta: { "page_size" => 15 }, rows: [ row.call("a", 100, 200), row.call("b", 300, 900) ] }
    after = { meta: { "page_size" => 15 }, rows: [ row.call("a", 80, 150), row.call("b", 200, nil) ] }

    report = ArticleSearchProductionEval::Pages.page_comparison(before, after)

    assert_includes report, "deep | 1 | 200 → 150 | 200 → 150 | 3 → 3"
    assert_includes report, "first | 2 | 100 → 80 | 300 → 200 | 3 → 3"
  end
end
