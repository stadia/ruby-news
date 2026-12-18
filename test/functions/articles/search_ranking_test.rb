# frozen_string_literal: true

require "test_helper"

class Articles::SearchRankingTest < ActiveSupport::TestCase
  setup do
    Article.kept.update_all(deleted_at: Time.current)
    @date = Time.utc(2026, 1, 1)
    @sequence = 0
  end

  test "같은 단계에서 제목 정확·태그·제목 부분·형태소·핵심 요약·상세 요약·본문 순으로 정렬한다" do
    exact = create_article(title: "RUNS")
    tag = create_article(tags: [ "runs" ])
    partial = create_article(title_ko: "Runs in Ruby")
    stem_ja = create_article(title_ja: "Running in production", published_at: @date + 1.hour)
    stem_ko = create_article(title_ko: "Running 실전 가이드")
    key_ko = create_article(summary_key: [ "Runs locally" ], published_at: @date + 1.hour)
    key_ja = create_article(summary_key_ja: [ "Runs faster" ])
    detail_ko = create_article(summary_detail: { "introduction" => "Many runs" }, published_at: @date + 1.hour)
    detail_ja = create_article(summary_detail_ja: { "conclusion" => "Fast runs" })
    body = create_article(body: "runs " * 50)

    assert_equal [
      [ exact, 100 ], [ tag, 90 ], [ partial, 80 ],
      [ stem_ja, 70 ], [ stem_ko, 70 ],
      [ key_ko, 50 ], [ key_ja, 50 ],
      [ detail_ko, 30 ], [ detail_ja, 30 ],
      [ body, 15 ]
    ], ranked("runs")
  end

  test "여러 필드가 겹치는 기사는 가장 높은 CASE 분기 점수 하나만 받는다" do
    title_overlap = create_article(
      title: "Runs guide",
      summary_key: [ "Runs key" ],
      summary_detail: { "introduction" => "Runs detail" },
      body: "runs " * 20
    )
    key_overlap = create_article(
      summary_key: [ "Runs key" ],
      summary_detail: { "introduction" => "Runs detail" },
      body: "runs " * 20
    )
    detail_overlap = create_article(
      summary_detail: { "introduction" => "Runs detail" },
      body: "runs " * 20
    )

    assert_equal [ [ title_overlap, 80 ], [ key_overlap, 50 ], [ detail_overlap, 30 ] ], ranked("runs")
  end

  test "세 언어 제목과 별칭의 중복은 가산하지 않고 발행일과 ID로 동점을 푼다" do
    repeated = create_article(title: "Solid Cable", title_ko: "SolidCable", title_ja: "Solid Cable",
                              tags: [ "Solid Cable", "SolidCable" ], published_at: @date - 1.day)
    korean = create_article(title_ko: "Solid Cable")
    japanese = create_article(title_ja: "SolidCable")
    undated = create_article(title: "Solid Cable", published_at: nil)
    expected = [ japanese, korean, repeated, undated ].map { |id| [ id, 100 ] }

    assert_equal expected, ranked("Solid Cable")
    assert_equal expected, ranked("SolidCable Solid Cable")
  end

  test "과거 Solid Objects 3위·Solid Cable 7위 순서를 후보로 주어도 직접 일치가 1위에 온다" do
    # 당시 관측한 순서는 벡터 후보 순서로만 재현한다. 모든 경쟁 기사는 본문에도 같은 기술명이 있다.
    historical = Array.new(7) do |i|
      case i
      when 2 then create_article(title: "Solid Objects", body: "Solid Cable " * 50)
      when 6 then create_article(title: "A deep dive into Solid Cable", tags: [ "Solid Cable" ])
      else create_article(title: "Related #{i}", body: "Solid Cable " * 10)
      end
    end
    objects, cable = historical.values_at(2, 6)

    [ "Solid Cable", "SolidCable" ].each do |term|
      [ historical, [] ].each do |vectors|
        ids = ranked(term, vectors).map(&:first)

        assert_equal cable, ids.first
        assert_operator ids.index(cable), :<, ids.index(objects)
        assert_equal historical.sort, ids.sort
      end
    end
  end

  test "전체 일치가 더 높은 점수의 일부 일치보다 앞서고 한 개념당 가장 강한 필드만 센다" do
    full = create_article(body: "Postgres Rails")
    mixed = create_article(title: "Rails", title_ja: "RoR", summary_body_ja: "PostgreSQL", tags: [ "레일즈" ])
    partial = create_article(title: "PostgreSQL")
    semantic = create_article(title: "데이터 저장")

    assert_equal [ [ mixed, 130 ], [ full, 30 ], [ partial, 100 ], [ semantic, nil ] ],
                 ranked("Rails PostgreSQL", [ semantic, partial, full ])
  end

  test "3개 개념은 3개 전체 일치가 고득점 2개 일부 일치보다 앞서고 1개 일치는 의미 전용으로만 남는다" do
    full_low = create_article(body: "Rails PostgreSQL Hotwire")
    partial_high = create_article(title: "Rails PostgreSQL")
    below_threshold = create_article(title: "Hotwire")
    below_with_vector = create_article(title: "Hotwire guide")

    assert_equal [ [ full_low, 45 ], [ partial_high, 160 ], [ below_with_vector, nil ] ],
                 ranked("Rails PostgreSQL Hotwire", [ below_with_vector ])
    assert_not_includes ranked("Rails PostgreSQL Hotwire").map(&:first), below_threshold
  end

  test "검색어 전체 일치 제목·태그는 공백 정규화와 GREATEST 규칙을 따르고 중복 가산하지 않는다" do
    exact = create_article(title_ja: "Rails PostgreSQL", tags: [ "Rails PostgreSQL" ])
    full_tag_only = create_article(tags: [ "Rails PostgreSQL" ], published_at: @date + 1.hour)
    full_tag_with_body = create_article(tags: [ "Rails PostgreSQL" ], body: "Rails PostgreSQL")
    partial = create_article(title: "Rails PostgreSQL guide")

    expected = [ [ exact, 200 ], [ full_tag_only, 180 ], [ full_tag_with_body, 180 ], [ partial, 160 ] ]

    assert_equal expected, ranked("Rails PostgreSQL")
    assert_equal expected, ranked("  Rails　  PostgreSQL  ")
  end

  test "기술명·별칭 경계는 긍정 제목에 80점을 주고 다른 기술명 제목은 15점으로 둔다" do
    java_hit = create_article(title: "Java 21 released")
    java_miss = create_article(title: "JavaScript", body: "Java")
    cpp_hit = create_article(title: "C++ 20 guide")
    cpp_miss = create_article(title: "C#", body: "C++")
    js_hit = create_article(title: "JS runtime")
    js_miss = create_article(title: "Node.js", body: "JavaScript")

    assert_equal [ [ java_hit, 80 ], [ java_miss, 15 ] ], ranked("Java")
    assert_equal [ [ cpp_hit, 80 ], [ cpp_miss, 15 ] ], ranked("C++")
    assert_equal [ [ java_miss, 100 ], [ js_hit, 80 ], [ js_miss, 15 ] ], ranked("JS")
  end

  test "짧은 영문 일반 단어는 다른 단어 내부 글자에 제목 80점을 주지 않는다" do
    ai_title = create_article(title: "AI 요약 도구")
    ai_summary = create_article(title: "Rails 8 출시", summary_key: [ "AI 기반 요약" ])
    ai_body = create_article(title: "Rails 8 가이드", body: "AI")
    go_title = create_article(title: "Go 1.23 출시")
    go_body = create_article(title: "Django 5와 MongoDB", body: "Go")
    r_body = create_article(title: "Rails 8", body: "R")

    assert_equal [ [ ai_title, 80 ], [ ai_summary, 50 ], [ ai_body, 15 ] ], ranked("ai")
    assert_equal [ [ go_title, 80 ], [ go_body, 15 ] ], ranked("go")
    assert_equal [ [ r_body, 15 ] ], ranked("r")
  end

  test "jsonb 요약의 줄바꿈 뒤 첫머리 기술명도 경계 패턴으로 정상 채점한다" do
    key_newline = create_article(summary_key: [ "첫 줄\nJava 21 도입" ], body: "Java")
    detail_newline = create_article(summary_detail: { "introduction" => "개요\nJava 21 변경" }, body: "Java")
    body_only = create_article(body: "Java")

    assert_equal [ [ key_newline, 50 ], [ detail_newline, 30 ], [ body_only, 15 ] ], ranked("Java")
  end

  test "LIKE 리터럴 기호 단어는 형태소 가점을 생략하고 문자 그대로 채점한다" do
    title_literal = create_article(title: "100% 속도 개선")
    title_number_only = create_article(title: "100 속도 개선", body: "100% 보장")

    assert_equal [ [ title_literal, 80 ], [ title_number_only, 15 ] ], ranked("100%")
  end

  private

  def create_article(tags: [], **fields)
    @sequence += 1
    url = "https://example.com/ranking/#{@sequence}"
    attributes = { title: "Neutral", title_ko: "기사", slug: "ranking-#{@sequence}", url:, origin_url: url,
                   published_at: @date, created_at: @date + @sequence.minutes }
    article = Article.find(Article.insert!(attributes.merge(fields)).rows.first.first)
    tags.each { |name| article.tags << ActsAsTaggableOn::Tag.find_or_create_by!(name:) }
    article.update_pg_search_document
    PgSearch::Document.where(searchable: article).update_all("tsvector_content_tsearch = to_tsvector('korean', content)")
    article.id
  end

  def ranked(term, vectors = [])
    Article.kept.confirmed.tiered_search_for(term, semantic_ids: vectors).pluck(:id, "search_hits.score")
  end
end
