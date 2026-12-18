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
    discard_during_timing = ->(**) { article.update_columns(deleted_at: Time.current) }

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
