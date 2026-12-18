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
    stem = create_article(title_ja: "Running in production")
    key = create_article(summary_key_ja: [ "Runs faster" ])
    detail = create_article(summary_detail: { "introduction" => "Many runs" })
    body = create_article(body: "runs " * 50)

    assert_equal [ [ exact, 100 ], [ tag, 90 ], [ partial, 80 ], [ stem, 70 ], [ key, 50 ], [ detail, 30 ], [ body, 15 ] ],
                 ranked("runs")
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

  test "과거 Solid Objects 3위·Solid Cable 7위 순서를 후보로 주어도 직접 일치가 상위에 온다" do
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

        assert_includes ids.first(5), cable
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

  test "두 개념을 모두 담은 정확한 제목은 같은 이름의 태그보다 우선한다" do
    exact = create_article(title_ja: "Rails PostgreSQL")
    tagged = create_article(tags: [ "Rails PostgreSQL", "Rails", "Postgres" ])
    partial = create_article(title: "Rails PostgreSQL guide")

    assert_equal [ [ exact, 200 ], [ tagged, 180 ], [ partial, 160 ] ], ranked("Rails PostgreSQL")
  end

  test "기술명 경계가 다른 제목을 본문 일치보다 높게 평가하지 않는다" do
    java = create_article(title: "JavaScript", body: "Java")
    cpp = create_article(title: "C#", body: "C++")
    js = create_article(title: "Node.js", body: "JavaScript")

    assert_equal [ [ java, 15 ] ], ranked("Java")
    assert_equal [ [ cpp, 15 ] ], ranked("C++")
    assert_includes ranked("JS"), [ js, 15 ]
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
