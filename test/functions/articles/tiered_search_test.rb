# frozen_string_literal: true

require "test_helper"

# 기사 목록 검색의 단계(전체 → 일부 → 의미 전용)와 단계 안의 BM25 순위.
class Articles::TieredSearchTest < ActiveSupport::TestCase
  include SearchCorpusPadding
  include ArticleSearchTexts

  setup do
    rebuild_search_index
    Article.kept.update_all(deleted_at: Time.current)
    @date = Time.utc(2026, 1, 1)
    @sequence = 0
    # BM25는 필드 평균 길이를 쓰므로 채움 기사도 운영처럼 모든 필드를 채운다.
    filler = "무관한 내용을 담은 채움 문장 하나"
    Article.where(id: pad_search_corpus.rows.flatten)
           .update_all(title: filler, title_ko: filler, search_key_text: filler, search_detail_text: filler, body: filler)
  end

  test "같은 단계에서 제목 → 핵심 요약 → 상세 요약 → 본문 순으로 정렬한다" do
    # id desc만으로 통과하지 않도록 기대 순서(높은 가중치 먼저)와 같은 순서로 생성한다.
    title = create_article(title: "Kamal 배포")
    key = create_article(search_key_text: "Kamal 배포")
    detail = create_article(search_detail_text: "Kamal 배포")
    body = create_article(body: "Kamal 배포")

    assert_equal [ title, key, detail, body ], ranked("kamal")
  end

  test "전체 일치가 점수가 더 높은 일부 일치보다 앞선다" do
    full = create_article(body: "PostgreSQL 이야기와 여러 다른 내용 그리고 Hotwire")
    partial = create_article(title: "PostgreSQL PostgreSQL", title_ja: "PostgreSQL", search_key_text: "PostgreSQL")
    2.times { create_article(body: "Hotwire") }

    assert_equal [ full, partial ], ranked("Hotwire PostgreSQL").first(2)
  end

  test "조사와 어미가 붙은 질의도 어간이 나오는 기사를 찾는다" do
    article = create_article(title: "Rails 앱 운영", body: "에이전트 관리 자동화")

    [ "레일즈의 앱을 관리하는 에이전트가", "Rails에서 앱은" ].each do |term|
      assert_equal [ article ], full_matches(term), term
      assert_equal [ article ], Article.kept.full_text_search_for(term).pluck(:id), term
    end
    assert_equal [ article ], Article.kept.full_text_search_for("에이전트가 or 없는단어").pluck(:id)
  end

  test "단어 앞뒤에 붙은 기호는 무시한다" do
    article = create_article(body: "ruby 소식 요청 100 건")

    [ "ruby*", "ruby…", "“ruby”", "ruby\\", "100%", "소식~" ].each do |term|
      assert_equal [ article ], full_matches(term), term
      assert_equal [ article ], Article.kept.full_text_search_for(term).pluck(:id), term
    end
  end

  test "두 하이픈으로 시작하는 옵션은 제외어가 아니라 찾을 단어다" do
    option = create_article(body: "ruby --yjit 옵션")
    ruby = create_article(body: "ruby 소식")

    { "--yjit" => option, "ruby --yjit" => option, "ruby -yjit" => ruby }.each do |term, expected|
      assert_equal [ expected ], Article.kept.full_text_search_for(term).where(body: [ "ruby --yjit 옵션", "ruby 소식" ]).pluck(:id), term
    end
  end

  test "한 단어 질의에서 태그 점수를 두 번 더하지 않는다" do
    tagged = create_article(title: "Deploy tool", tags: [ "kamal" ])

    score, idf = Article.kept.tiered_search_for("kamal").where(id: tagged)
                        .pluck("search_hits.score", Arel.sql("(SELECT idf FROM concept_idf)")).first

    assert_in_delta Articles::KeywordSearch::TAG_WEIGHT * idf, score, 0.001
  end

  test "일부 일치는 드문 단어가 맞은 기사가 먼저고 흔한 단어만 맞은 기사는 뺀다" do
    # wolfram·xylophone은 드물고 yarrow·zinnia는 흔하다.
    two_rare = create_article(body: "wolfram xylophone")
    three_mixed = create_article(body: "wolfram yarrow zinnia")
    common_pair = create_article(body: "yarrow zinnia")
    15.times { create_article(body: "yarrow zinnia filler") }

    ids = ranked("wolfram xylophone yarrow zinnia")

    assert_equal [ two_rare, three_mixed ], ids
    assert_not_includes ids, common_pair
  end

  test "제목 일치가 태그만 맞는 최신 글보다 앞서고 태그는 본문만 맞은 글보다 앞선다" do
    tag_only = create_article(tags: [ "kamal" ], published_at: @date + 1.day)
    titled = create_article(title: "Kamal 2 배포 가이드")
    body = create_article(body: "여러 도구 가운데 Kamal 이야기를 조금 한다")

    assert_equal [ titled, tag_only, body ], ranked("Kamal")
  end

  test "흔한 단어도 제목 일치가 태그만 맞는 글보다 앞선다" do
    tag_only = create_article(tags: [ "rails" ], published_at: @date + 1.day)
    titled = create_article(title: "Rails 가이드")
    15.times { create_article(body: "Rails") }

    ids = ranked("Rails")

    assert_operator ids.index(titled), :<, ids.index(tag_only)
  end

  test "드문 별칭 표기(레일즈)로 쓴 제목이 주제가 맞는 제목보다 앞서지 않는다" do
    20.times { create_article(body: "Rails 소식") }
    topic = create_article(title: "Rails 소식", title_ko: "Rails 소식", search_key_text: "캐시")
    spelling = create_article(title: "Rails 소식", title_ko: "레일즈 소식", body: "캐시")

    assert_equal [ topic, spelling ], ranked("Rails 캐시").first(2)
    assert_equal ranked("Rails 캐시"), ranked("레일즈 캐시")
  end

  test "별칭 단일 질의에서 같은 필드에 맞은 출시 글은 빈도가 낮은 최신 글보다 앞선다" do
    # 운영 순위 7→50을 모사한다. 기사 ID·발행일·제목의 버전 숫자에 특별한 가중치를 주지 않는다.
    body = ->(frequency) { ([ "PostgreSQL" ] * frequency + [ "feature" ] * (32 - frequency)).join(" ") }
    release = create_article(title: "PostgreSQL 18 release", body: body.call(4), published_at: @date - 1.day)
    stronger = Array.new(6) { create_article(title: "PostgreSQL 17 release", body: body.call(8)) }
    weaker = Array.new(43) { create_article(title: "PostgreSQL 17 release", body: body.call(1)) }
    all = [ release, *stronger, *weaker ]

    %w[postgresql postgres].each do |term|
      ids = ranked(term, neighbors: [ *weaker, *stronger, release ])

      assert_equal all.sort, ids.sort, term
      assert_equal stronger.sort, ids.first(6).sort, term
      assert_equal release, ids.fetch(6), term
    end
  end

  test "별칭의 빈도가 같으면 짧은 필드가 긴 필드보다 앞선다" do
    short = create_article(body: "Rails deployment", published_at: @date - 1.day)
    long = create_article(body: "Rails #{'deployment ' * 250}", published_at: @date + 1.day)

    assert_equal [ short, long ], ranked("rails", neighbors: [ long, short ])
  end

  test "같은 빈도와 길이의 별칭은 표기별 출현 문서 수가 달라도 동점이다" do
    # 같은 필드에서 희귀 표기와 흔한 표기의 df를 의도적으로 다르게 만든다.
    20.times { create_article(body: "PostgreSQL feature") }
    common = create_article(body: "PostgreSQL feature")
    rare = create_article(body: "Postgres feature")
    stronger = create_article(body: "PostgreSQL PostgreSQL")

    %w[postgresql postgres].each do |term|
      assert_equal stronger, ranked(term, neighbors: [ rare, common ]).first, term
      [ [ common, rare ], [ rare, common ] ].each do |neighbors|
        ids = ranked(term, neighbors:).select { |id| [ common, rare ].include?(id) }

        assert_equal neighbors, ids, term
      end
    end
  end

  test "별칭 병기는 표기별 빈도를 합산한 것처럼 보상하지 않는다" do
    single = create_article(body: "PostgreSQL PostgreSQL feature", published_at: @date - 1.day)
    bilingual = create_article(body: "PostgreSQL Postgres feature", published_at: @date + 1.day)

    assert_equal [ single, bilingual ], ranked("postgresql", neighbors: [ bilingual, single ])
  end

  test "별칭 빈도 보정은 기존 필드와 태그 점수 우선순위를 넘지 않는다" do
    title = create_article(title: "Rails guide", published_at: @date - 1.day)
    tag = create_article(tags: [ "rails" ])
    body = create_article(body: ("Rails " * 100).strip, published_at: @date + 1.day)

    assert_equal [ title, tag, body ], ranked("rails", neighbors: [ body, tag, title ])
  end

  test "호출자 범위에서 별칭 개념 IDF가 0이어도 같은 필드의 빈도를 구분한다" do
    strong = create_article(body: "PostgreSQL PostgreSQL feature", published_at: @date - 1.day)
    weak = create_article(body: "PostgreSQL index feature", published_at: @date + 1.day)
    scope = Article.kept.confirmed.where(id: [ strong, weak ]).tiered_search_for("postgresql", vector_ids: [ weak, strong ])

    assert_equal [ strong, weak ], scope.pluck(:id)
    assert_equal [ 0.0 ], scope.pluck(Arel.sql("(SELECT idf FROM concept_idf)")).uniq
  end

  test "버전이 제목에 맞은 기사가 본문에만 맞은 기사보다 앞선다" do
    20.times { create_article(body: "캐시 소식") }
    version = create_article(title: "8 버전", body: "캐시")
    word = create_article(search_key_text: "캐시를 소개하는 채움 문장 하나", body: "8 버전")

    assert_equal [ version, word ], ranked("캐시 8").first(2)
  end

  test "밑줄 이름은 공백으로 쓴 제목도 찾아 본문만 맞은 기사보다 앞세운다" do
    title = create_article(title: "Solid Queue 소개")
    body = create_article(search_detail_text: "solid_queue 설정", body: "solid_queue solid_queue")
    create_article(title: "Solid 원칙과 Queue", body: "Solid Queue")

    assert_equal [ title, body ], ranked("solid_queue")
    assert_nothing_raised { ranked("_") }
  end

  test "질의가 제목에 붙어 나오는 기사가 흩어져 나오는 기사보다 앞선다" do
    scattered = create_article(title: "AI Code Audits with Claude", published_at: @date + 1.day)
    phrase = create_article(title: "Claude Code 실전 가이드 모음")

    assert_equal [ phrase, scattered ], ranked("Claude Code")
  end

  test "제목 구문은 Rails8·Rails 8.1도 전체 일치로 보고 8단계보다 앞세우며 18은 전체 일치로 보지 않는다" do
    accepted = [ "Rails 8 출시", "Rails8 소개", "Rails 8.1 변경점", "Rails 8의 새 기능" ].map { |title| create_article(title:) }
    steps = create_article(title: "Rails 앱을 위한 8단계", tags: [ "rails" ], published_at: @date + 1.day)
    create_article(title: "Rails 18 tips")

    [ "Rails 8", "레일즈 8" ].each do |term|
      assert_equal accepted.sort + [ steps ], full_matches(term).then { |ids| ids.first(4).sort + ids.drop(4) }, term
    end
  end

  test "제목 구문은 기술명 경계를 지킨다" do
    create_article(title: "Modern C++ guide")
    modern_c = create_article(title: "Modern C guide")

    assert_equal [ modern_c ], full_matches("Modern C")
  end

  test "C 계열과 한글이 섞인 질의는 C만으로 전체 일치가 되지 않는다" do
    create_article(title: "C++ 튜토리얼")
    matched = create_article(title: "C++ 성능 최적화")

    assert_equal [ matched ], full_matches("C++ 성능")
  end

  test "점·밑줄이 든 기술명은 더 긴 식별자 안의 세그먼트와 심볼을 찾고 제목 순위를 유지한다" do
    cases = {
      "Rails.logger" => "Rails.logger.info 사용법",
      "claude_code" => "CLAUDE_CODE_USE_BEDROCK 설정",
      "solid_queue" => "solid_queue_jobs 테이블",
      "rubyonrails.org" => "guides.rubyonrails.org 개편",
      "ruby_llm" => "ruby_llm.chat 호출 예",
      "Array#each_slice" => "Ruby Array#each_slice 사용법"
    }

    cases.each do |term, title|
      article = create_article(title:)

      assert_includes full_matches(term), article, "#{term} -> #{title}"
    end

    # 경계 없는 확장 식별자는 매칭하지 않는다.
    non_match = create_article(title: "solid_queued와 claude_coder 안내")

    assert_not_includes full_matches("solid_queue"), non_match
    assert_not_includes full_matches("claude_code"), non_match

    # 점·밑줄 이름도 제목 정확 일치가 태그만 맞은 글보다 앞선다(BM25 유지).
    tag_only = create_article(title: "AI 도구 모음", tags: [ "claude_code" ], published_at: @date + 1.day)
    titled = create_article(title: "claude_code 실전 가이드")
    ids = ranked("claude_code")

    assert_operator ids.index(titled), :<, ids.index(tag_only)
  end

  test "버전 검색은 사전 릴리스 표기도 찾고 앞뒤 다른 숫자는 제외한다" do
    beta = create_article(title: "Rails 8.0.0.beta1 출시")
    rc = create_article(title: "Ruby 4.0rc1 공개")
    wrong = create_article(title: "Ruby 4.05 안내")

    assert_includes full_matches("8.0"), beta
    assert_includes full_matches("4.0"), rc
    assert_not_includes full_matches("4.0"), wrong
  end

  test "조사가 붙은 기술명·버전과 세 언어가 섞인 질의도 경계를 지킨다" do
    cpp = create_article(title: "C++ 안내")
    version = create_article(title: "Ruby 4.0 안내")
    queue = create_article(title: "solid_queue 안내")
    mixed = create_article(title: "Rails 성능", title_ja: "ブラウザーの改善")
    create_article(title: "C 안내")
    create_article(title: "Ruby 4.05 안내")
    create_article(title: "solid_queued 안내")
    create_article(title: "Rails 성능")

    { "C++로" => cpp, "4.0으로" => version, "solid_queue를" => queue, "레일즈로 ブラウザ 성능이" => mixed }.each do |term, article|
      assert_equal [ article ], full_matches(term), term
    end
  end

  test "조사 이·로·인이 붙은 질의도 어간이 나오는 기사를 찾는다" do
    assert_equal %w[성능 서버 도구], Articles::KoreanEndings.strip(%w[성능이 서버로 도구인])

    rails = create_article(title: "Rails 배포 가이드")

    assert_includes full_matches("레일즈로 배포"), rails
  end

  test "마이그레이션으로 typmod를 등록하면 읽기 전용 트랜잭션에서도 검색이 예외 없이 동작한다" do
    require Rails.root.join("db/migrate/20261222000003_register_paradedb_search_typmods")
    RegisterParadedbSearchTypmods.new.up
    article = create_article(title: "레일즈 배포와 solid_queue ブラウザ")

    Article.transaction do
      Article.connection.execute("SET LOCAL transaction_read_only = on")

      assert_includes ranked("레일즈 배포"), article
      assert_includes ranked("solid_queue"), article
      assert_includes ranked("ブラウザ"), article
    end
  end

  test "MIN_INFORMATION 경계 미만이면 절반 이상 일치해도 일부 일치에서 제외한다" do
    # 기본 채움 20건 + 아래 14건 = 총 34건. 각 개념 df=7이면 IDF = ln(34/7) = 1.580 < ln(5) = 1.6094.
    # 두 개념의 IDF가 같아 절반(50%) 조건은 통과하므로 MIN_INFORMATION 조건만으로 탈락해야 한다.
    7.times { create_article(body: "commonminprobe1") }
    7.times { create_article(body: "commonminprobe2") }

    assert_empty ranked("commonminprobe1 commonminprobe2")
  end

  test "벡터 순위가 BM25 점수를 넘지 않고 근거 부족 벡터 후보는 tier 0에서 점수와 무관하게 벡터 순서를 지킨다" do
    high = create_article(title: "Kamal 배포")
    low = create_article(body: "Kamal 배포")
    weak_near = create_article(body: "commonvecprobe")
    weak_far = create_article(title: "commonvecprobe commonvecprobe")
    6.times { create_article(body: "commonvecprobe") }

    assert_equal [ high, low ], ranked("Kamal", neighbors: [ low, high ])
    assert_equal [ high, low, weak_near, weak_far ],
      ranked("Kamal commonvecprobe", semantic: [ weak_near, weak_far ])
  end

  test "질의 전체 태그는 공백·점을 밑줄로 쓴 표기도 전체 일치로 찾는다" do
    claude = create_article(tags: [ "claude_code" ])
    ruby = create_article(tags: [ "ruby_4_0" ])

    assert_equal [ claude ], full_matches("Claude Code")
    assert_equal [ ruby ], full_matches("Ruby 4.0")
    assert_includes Article.full_text_search_for("Ruby 4.0").ids, ruby
  end

  test "숫자·버전만 맞은 기사는 일부 일치로 인정하지 않는다" do
    number_only = create_article(title: "8 tips for Hotwire")
    rails_only = create_article(title: "Rails guide")

    ids = ranked("Rails 8")

    assert_includes ids, rails_only
    assert_not_includes ids, number_only
  end

  test "삭제·미확정 기사의 태그는 IDF와 일부 일치 자격을 바꾸지 않는다" do
    tag_only = create_article(tags: [ "raretagprobe" ])
    10.times { create_article(body: "commonprobe") }
    20.times { create_article(tags: [ "raretagprobe" ], deleted_at: Time.current) }
    20.times { create_article(tags: [ "raretagprobe" ], title_ko: nil) }

    assert_equal tag_only, ranked("commonprobe raretagprobe").first
  end

  test "문서가 없는 개념은 IDF 합에서 빼고 전체 일치로 올리지 않는다" do
    rare = create_article(body: "quokka")

    hits = Article.kept.confirmed.tiered_search_for("quokka zzqqxxunknown").pluck(:id, "search_hits.matched")

    assert_equal [ [ rare, 1 ] ], hits
    assert_empty ranked("zzqqxxunknown yyqqxxunknown")
  end

  test "IDF가 정확히 절반이면 일부 일치에 포함하고 그보다 적으면 제외한다" do
    half = create_article(body: "quokka wombat alpaca")
    create_article(body: "zebra raccoon")
    create_article(body: "otter")

    assert_equal [ half ], ranked("quokka wombat alpaca zebra raccoon otter")
  end

  test "점수가 같으면 최근접 순위, 발행일, ID 순으로 정한다" do
    older = create_article(body: "kamal", published_at: @date - 2.days)
    newer = create_article(body: "kamal", published_at: @date)
    newest = create_article(body: "kamal", published_at: @date + 1.day)

    assert_equal [ newest, newer, older ], ranked("Kamal")
    assert_equal [ older, newer, newest ], ranked("Kamal", neighbors: [ older, newer ])
  end

  test "의미 전용 기사는 키워드 기사 뒤에서 벡터 순서를 지키고 기사는 한 번만 나온다" do
    hit = create_article(title: "Kamal", tags: [ "kamal" ], body: "Kamal")
    near, far = create_article, create_article

    assert_equal [ hit, far, near ], ranked("Kamal", semantic: [ far, hit, near ])
  end

  test "밑줄 공백 치환은 불용어·앞뒤 밑줄 식별자를 오탐하지 않고 조사·물음표가 붙은 이름은 찾는다" do
    has_many_false = create_article(title: "Ruby has many faces")
    respond_to_false = create_article(title: "How to respond to incidents")
    method_false = create_article(title: "Choosing a payment method")
    why_false = create_article(title: "Why Rails is great")
    solid_queue = create_article(title: "Solid Queue 도입기")

    assert_not_includes full_matches("has_many"), has_many_false
    assert_not_includes full_matches("respond_to"), respond_to_false
    assert_not_includes full_matches("__method__"), method_false
    assert_not_includes full_matches("_why"), why_false
    assert_includes full_matches("solid_queue를"), solid_queue
    assert_includes full_matches("solid_queue?"), solid_queue
  end

  test "별칭을 여러 표기로 병기한 요약·본문보다 제목 일치가 앞서고 Node.js와 NodeJS 제목은 같은 점수를 받는다" do
    titled = create_article(title: "Rails 가이드")
    mentioned = create_article(search_detail_text: "레일즈(Rails, RoR) 요약", body: "레일즈 Rails RoR 본문")

    ids = ranked("rails")

    assert_operator ids.index(titled), :<, ids.index(mentioned)

    node_dot = create_article(title: "Node.js 가이드")
    node_plain = create_article(title: "NodeJS 가이드")
    scores = Article.kept.confirmed.tiered_search_for("node.js")
                    .where(id: [ node_dot, node_plain ])
                    .pluck(:id, "search_hits.score").to_h

    assert_in_delta scores.fetch(node_dot), scores.fetch(node_plain), 0.001
  end

  test "불용어와 술어만 있는 질의와 명시적 문법 제외어가 술어 어간을 잃지 않는다" do
    prevent_article = create_article(title: "Rails 메모리 누수를 막는 법")
    other_rails = create_article(title: "Rails 라우팅 소개")
    crash_article = create_article(title: "Rails 서버가 죽는 원인")

    assert_includes ranked("on 막으려면"), prevent_article
    assert_includes Article.kept.full_text_search_for("on 막으려면").ids, prevent_article
    assert_includes ranked("rails 왜 죽나요"), crash_article

    excluded_ids = Article.kept.full_text_search_for("rails -라우팅 -막으려면").ids

    assert_not_includes excluded_ids, prevent_article
    assert_not_includes excluded_ids, other_rails
    assert_includes excluded_ids, crash_article
  end

  private

  def create_article(tags: [], **fields)
    @sequence += 1
    url = "https://example.com/ranking/#{@sequence}"
    attributes = { title: "Neutral", title_ko: "기사", slug: "ranking-#{@sequence}", url:, origin_url: url,
                   published_at: @date, created_at: @date + @sequence.minutes }
    article = Article.find(Article.insert!(attributes.merge(fields)).rows.first.first)
    tags.each { |name| article.tags << ActsAsTaggableOn::Tag.find_or_create_by!(name:) }
    article.id
  end

  def ranked(term, semantic: [], neighbors: [])
    Article.kept.confirmed.tiered_search_for(term, semantic_ids: semantic, vector_ids: neighbors).pluck(:id)
  end

  def full_matches(term)
    Article.kept.confirmed.tiered_search_for(term).where("search_hits.tier = 2").pluck(:id)
  end
end
