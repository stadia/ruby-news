# frozen_string_literal: true

require "test_helper"
require_relative "../../support/article_search_quality"

class Articles::SearchQualityTest < ActiveSupport::TestCase
  include ArticleSearchQuality
  include ArticleSearchTexts

  test "지표는 미검색 정답과 10개 미만의 결과도 분모에 포함한다" do
    assert_equal [ "1/3", "0.667", "0.200", "0.463" ],
                 scores([ :miss, :a, :other, :x, :y, :b ], %i[a b c])
    assert_equal [ "0/1", "0.000", "0.000", "0.000" ], scores([], [ :a ])
    assert_equal [ "0/1", "0.000", "0.000", "0.000" ], scores(Array.new(50, :x) + [ :a ], [ :a ])
  end

  test "검색 후보·결합 순위와 품질을 임베딩 정상 및 장애 기준선과 비교한다" do
    rebuild_search_index
    seed_corpus
    report = quality_report
    path = Rails.root.join("docs/quality/article-search-baseline.md")
    if ENV["ARTICLE_SEARCH_BASELINE_WRITE"] == "1"
      refute_predicate ENV["CI"], :present?, "CI 환경에서는 ARTICLE_SEARCH_BASELINE_WRITE=1을 허용하지 않습니다"
      File.write(path, report)
    end

    assert_predicate path, :exist?, "기준선 파일이 없습니다: #{path} (ARTICLE_SEARCH_BASELINE_WRITE=1로 생성하세요)"
    assert_equal File.read(path), report
  end
end
