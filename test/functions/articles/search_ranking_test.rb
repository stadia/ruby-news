# frozen_string_literal: true

require "test_helper"

class Articles::SearchRankingTest < ActiveSupport::TestCase
  include SearchCorpusPadding

  setup do
    Article.kept.update_all(deleted_at: Time.current)
    @date = Time.utc(2026, 1, 1)
    @sequence = 0
  end

  test "같은 단계에서 제목 정확·제목 부분·태그·형태소·핵심 요약·상세 요약·본문 순으로 정렬한다" do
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
      # 제목 구문 등급이 점수보다 먼저라 태그만 맞는 기사(90)는 제목 부분 일치(80) 뒤에 온다(#1369).
      [ exact, 100 ], [ partial, 80 ], [ tag, 90 ],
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
    # 제목과 태그가 모두 맞는 repeated가 제목만 맞는 기사보다 앞선다(#1369).
    expected = [ repeated, japanese, korean, undated ].map { |id| [ id, 100 ] }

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
    pad_search_corpus
    full = create_article(body: "Postgres Rails")
    mixed = create_article(title: "Rails", title_ja: "RoR", summary_body_ja: "PostgreSQL", tags: [ "레일즈" ])
    partial = create_article(title: "PostgreSQL")
    semantic = create_article(title: "데이터 저장")
    # Rails를 PostgreSQL보다 흔하게 둬 PostgreSQL만 맞은 partial이 IDF 합 절반을 넘게 한다. Rails만 맞은 기사는 탈락한다.
    2.times { create_article(body: "Rails") }

    assert_equal [ [ mixed, 130 ], [ full, 30 ], [ partial, 100 ], [ semantic, nil ] ],
                 ranked("Rails PostgreSQL", [ semantic, partial, full ])
  end

  test "3개 개념은 3개 전체 일치가 고득점 2개 일부 일치보다 앞서고 1개 일치는 의미 전용으로만 남는다" do
    pad_search_corpus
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

    # 제목 구문(partial의 "Rails PostgreSQL guide")이 태그만 맞는 기사보다 앞선다(#1369).
    expected = [ [ exact, 200 ], [ partial, 160 ], [ full_tag_only, 180 ], [ full_tag_with_body, 180 ] ]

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

  test "검색 문서의 요약 평문은 저장과 색인 재구축 때 갱신되고 JSON 키나 이스케이프 문자는 섞이지 않는다" do
    id = create_article(user_id: users(:john).id, summary_key: [ "alpha\nC++", nil, "beta" ], summary_key_ja: [ "日本語" ],
                        summary_body: "본문", summary_body_ja: "要約", summary_detail: { introduction: "상세" },
                        summary_detail_ja: { conclusion: "結論" })
    article = Article.find(id)
    fields = -> { PgSearch::Document.where(searchable: article).pick(:search_key_text, :search_detail_text) }

    assert_equal [ "alpha\nC++\x1Fbeta\x1F日本語", "본문\x1F要約\x1F상세\x1F結論" ], fields.call
    assert_not_includes Article.column_names, "search_detail_text"

    article.update!(summary_key: [], summary_key_ja: nil, summary_body: nil, summary_body_ja: nil,
                    summary_detail: {}, summary_detail_ja: { introduction: "変更" })

    assert_equal [ "", "変更" ], fields.call

    PgSearch::Multisearch.rebuild(Article)

    assert_equal [ "", "変更" ], fields.call
  end

  test "상세 요약은 jsonb 키 순서로 저장하고 비 Hash 값은 무시한다" do
    id = create_article(user_id: users(:john).id,
                        summary_body: "본문",
                        summary_detail: { "introduction" => "서론", "conclusion" => "결론" },
                        summary_detail_ja: "레거시 문자열")
    article = Article.find(id)
    detail_text = -> { PgSearch::Document.where(searchable: article).pick(:search_detail_text) }

    assert_equal "본문\x1F결론\x1F서론", detail_text.call

    PgSearch::Multisearch.rebuild(Article)

    assert_equal "본문\x1F결론\x1F서론", detail_text.call

    article.update!(summary_detail: [ "배열" ], summary_detail_ja: nil)

    assert_equal "본문", detail_text.call
  end

  test "필드 채점은 저장된 요약을 쓰고 검색 시 JSONB를 전개하지 않는다" do
    sql = Article.kept.confirmed.tiered_search_for("Claude Code").to_sql

    assert_includes sql, "pg_search_documents.search_key_text"
    assert_includes sql, "pg_search_documents.search_detail_text"
    assert_not_includes sql, "jsonb_path_query"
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

  test "같은 단계에서 제목 구문+전체 태그 → 제목 구문 → 전체 태그 → 분산 일치 순으로 등급을 먼저 비교한다" do
    both = create_article(title: "Claude Code 실전", tags: [ "claude_code" ])
    title = create_article(title_ko: "Claude Code 도입기")
    tag = create_article(tags: [ "Claude Code" ], summary_key: [ "Claude", "Code" ])
    underscore_tag = create_article(tags: [ "claude_code" ], published_at: @date - 1.day)
    scattered = create_article(title: "AI Code Audits", tags: [ "claude" ])

    assert_equal [ both, title, tag, underscore_tag, scattered ], ranked("Claude Code").map(&:first)
  end

  test "단일 개념도 제목 직접 일치가 태그만 맞는 최신 글보다 앞선다" do
    tag_only = create_article(tags: [ "kamal" ], published_at: @date + 1.day)
    titled = create_article(title: "Kamal 2 배포 가이드")

    assert_equal [ titled, tag_only ], ranked("Kamal").map(&:first)
  end

  test "질의 전체 태그는 밑줄 저장 표기도 찾고 버전의 점을 밑줄로 본다" do
    rails = create_article(tags: [ "rails_8" ])
    ruby = create_article(tags: [ "ruby_4_0" ])

    assert_equal [ rails ], ranked("Rails 8").map(&:first)
    assert_equal [ ruby ], ranked("Ruby 4.0").map(&:first)
  end

  test "제목 구문은 버전 경계를 지켜 Rails8·Rails_8·Rails 8.1·Rails 8의는 인정하고 8단계·18은 인정하지 않는다" do
    pad_search_corpus
    accepted = [ "Rails 8 출시", "Rails8 소개", "Rails_8 정리", "Rails 8.1 변경점", "Rails 8의 새 기능" ]
                 .map { |title| create_article(title:, published_at: @date - 1.day) }
    steps = create_article(title: "Rails 앱을 위한 8단계", tags: [ "rails" ])
    eighteen = create_article(title: "Rails 18 tips")

    ids = ranked("Rails 8").map(&:first)

    assert_equal accepted.sort, ids.first(accepted.size).sort
    assert_operator ids.index(steps), :>, accepted.size - 1
    # Rails 18은 8보다 흔한 rails만 맞아 IDF 합 절반에 못 미친다(#1369).
    assert_not_includes ids, eighteen
  end

  test "제목 구문은 개념 사이에 구분자를 요구하고(이름+버전만 예외) 기술명 경계를 지킨다" do
    modern_cpp = create_article(title: "Modern C++ guide")
    joined = create_article(title: "Swift12 notes")
    hotwire = create_article(title: "HotwireNative 팁", body: "Hotwire Native")

    assert_equal 0, grade("Modern C", modern_cpp)
    assert_equal 0, grade("Swift 1 2", joined)
    assert_equal 0, grade("Hotwire Native", hotwire)
    assert_equal 2, grade("Swift 12", joined)
  end

  test "질의 전체 태그는 한 개념이어도 밑줄 저장 표기를 찾는다" do
    tagged = create_article(tags: [ "4_0" ])

    assert_equal [ tagged ], Article.kept.confirmed.tiered_search_for("4.0").ids
    assert_includes Article.full_text_search_for("4.0").ids, tagged
  end

  test "버전 개념은 하위 버전과 맞고 다른 버전의 일부·접두 숫자와는 맞지 않는다" do
    patch = create_article(body: "Ruby 4.0.10 Released")
    other = create_article(body: "Ruby 3.4.0 Released")
    prefix = create_article(body: "4.05 beta")
    minor = create_article(body: "Rails 8.1 출시")
    eighty = create_article(body: "80 items")

    assert_equal [ patch ], ranked("4.0").map(&:first)
    assert_equal [ minor ], ranked("8").map(&:first)
    assert_not_includes ranked("4.0").map(&:first), other
    assert_not_includes ranked("4.0").map(&:first), prefix
    assert_not_includes ranked("8").map(&:first), eighty
  end

  test "버전 제목 점수는 다른 버전의 일부나 8단계에 제목 점수를 주지 않는다" do
    steps = create_article(title: "코너센스의 8단계", body: "8")
    other = create_article(title: "Ruby 3.4.0 Released", body: "4.0")

    assert_equal [ [ steps, 15 ] ], ranked("8")
    assert_equal [ [ other, 15 ] ], ranked("4.0")
  end

  test "숫자·버전만 맞은 기사는 일부 일치로 인정하지 않는다" do
    pad_search_corpus
    number_only = create_article(title: "8 tips for Hotwire")
    rails_only = create_article(title: "Rails guide")

    ids = ranked("Rails 8").map(&:first)

    assert_includes ids, rails_only
    assert_not_includes ids, number_only
  end

  test "일부 일치 자격과 순서는 일치 개념 수가 아니라 일치 IDF 합으로 정한다" do
    # N=20. IDF: wolfram ln(20/2), xylophone ln(20/1), yarrow·zinnia ln(20/10). 질의 합 약 6.7, 절반 약 3.3.
    two_rare = create_article(body: "wolfram xylophone")
    three_mixed = create_article(body: "wolfram yarrow zinnia")
    common_pair = create_article(body: "yarrow zinnia")
    8.times { create_article(body: "yarrow zinnia filler") }
    9.times { create_article(body: "neutral") }

    ids = ranked("wolfram xylophone yarrow zinnia").map(&:first)

    assert_equal [ two_rare, three_mixed ], ids
    assert_not_includes ids, common_pair
  end

  test "같은 개념을 다른 순서로 읽어도 일부 일치 IDF 합이 같아 필드 점수로 순위를 정한다" do
    sql = <<~SQL
      WITH concept_hits(article_id, concept, score, tagged, titled) AS (
        VALUES (1, 1, 80, false, false), (1, 2, 15, false, false), (1, 3, 15, false, false),
               (2, 3, 15, false, false), (2, 2, 15, false, false), (2, 1, 50, false, false)
      ), concept_idf(concept, idf) AS (
        VALUES (1, 0.1::float), (2, 0.2::float), (3, 2.0::float), (4, 1.0::float)
      ), ranked AS (#{Articles::SearchMatcher.tier_hits(4).to_sql})
      SELECT article_id, idf FROM ranked ORDER BY idf DESC, score DESC
    SQL
    rows = Article.connection.select_rows(sql)

    assert_equal [ 1, 2 ], rows.map(&:first)
    assert_equal 1, rows.map(&:last).uniq.size
  end

  test "IDF가 정확히 절반이면 일부 일치에 포함하고 그보다 적으면 제외한다" do
    # N=8, 여섯 개념의 df=1. 세 개념 합은 부동소수점에서 전체 합의 절반보다 1 ULP 작다.
    half = create_article(body: "quokka wombat alpaca")
    create_article(body: "zebra raccoon")
    create_article(body: "otter")
    pad_search_corpus(5)

    assert_equal [ half ], ranked("quokka wombat alpaca zebra raccoon otter").map(&:first)
  end

  test "삭제·미확정 기사의 태그는 공개 검색의 IDF와 일부 일치 자격을 바꾸지 않는다" do
    pad_search_corpus
    tag_only = create_article(tags: [ "raretagprobe" ])
    10.times { create_article(body: "commonprobe") }
    # 공개 df=1인 태그를 비공개 기사 40건에 붙여도 df>N이 되어 IDF가 음수로 뒤집히지 않아야 한다.
    20.times { create_article(tags: [ "raretagprobe" ], deleted_at: Time.current) }
    20.times { create_article(tags: [ "raretagprobe" ], title_ko: nil) }

    ids = ranked("commonprobe raretagprobe").map(&:first)

    assert_equal tag_only, ids.first
  end

  test "모든 단어가 흔하면 최소 정보량 ln(5)에 못 미쳐 일부 일치가 없다" do
    # N=4, alpha·beta df=3: IDF ln(4/3)은 한 단어만 맞으면 ln(5)에 못 미친다.
    both = create_article(body: "alpha beta")
    other = create_article(body: "alpha beta neutral")
    create_article(body: "alpha")
    create_article(body: "beta")

    assert_equal [ both, other ].sort, ranked("alpha beta").map(&:first).sort
  end

  test "문서가 없는 개념(df=0)은 IDF 합에서 빼고 전체 일치로 올리지 않는다" do
    rare = create_article(body: "quokka")
    9.times { create_article(body: "neutral") }

    hits = Article.kept.confirmed.tiered_search_for("quokka zzqqxxunknown").pluck(:id, "search_hits.matched")

    assert_equal [ [ rare, 1 ] ], hits
    assert_empty ranked("zzqqxxunknown yyqqxxunknown")
  end

  test "같은 단계·등급·점수면 HNSW 최근접 순위가 발행일보다 앞서고 순위 밖 기사는 그 뒤에 온다" do
    older = create_article(body: "kamal", published_at: @date - 2.days)
    newer = create_article(body: "kamal", published_at: @date)
    newest_unranked = create_article(body: "kamal", published_at: @date + 1.day)
    titled = create_article(title: "Kamal 배포", published_at: @date - 3.days)

    assert_equal [ titled, newest_unranked, newer, older ], ranked("Kamal").map(&:first)
    assert_equal [ titled, older, newer, newest_unranked ], ranked("Kamal", [], [ older, newer ]).map(&:first)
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

  def grade(term, article)
    Article.kept.confirmed.tiered_search_for(term).where(id: article).pick("search_hits.grade").to_i
  end

  def ranked(term, vectors = [], neighbors = [])
    Article.kept.confirmed.tiered_search_for(term, semantic_ids: vectors, vector_ids: neighbors).pluck(:id, "search_hits.score")
  end
end
