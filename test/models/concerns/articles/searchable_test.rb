# frozen_string_literal: true

require "test_helper"

# 기사 키워드 후보: 전문 검색, 부분 일치, 기술명 경계, 태그.
class Articles::SearchableTest < ActiveSupport::TestCase
  setup do
    PgSearch::Document.delete_all
    @both = articles(:ruby_article)
    @browser_only = articles(:similar_article)
    @interaction_only = articles(:site_only_article)
    @english = articles(:youtube_ruby_talk)
    @korean = articles(:korean_content_article)

    index_article(@both, "rails-jsdom: ブラウザなしでインタラクションをテストする Ruby")
    index_article(@browser_only, "ブラウザでページを表示する")
    index_article(@interaction_only, "インタラクションの設計")
    index_article(@english, "Ruby performance and Rails testing")
    index_article(@korean, "레일스 성능 개선과 테스트")
  end

  test "일본어 복수 검색어는 ASCII 공백으로 나누어 모두 일치해야 한다" do
    assert_equal [ @both.id ], Article.full_text_search_for("ブラウザ インタラクション").pluck(:id)
  end

  test "일본어 복수 검색어는 전각 공백으로 나누어 모두 일치해야 한다" do
    assert_equal [ @both.id ], Article.full_text_search_for("ブラウザ　インタラクション").pluck(:id)
  end

  test "일본어 검색어의 앞뒤와 반복 공백 및 단어 순서를 정규화한다" do
    assert_equal [ @both.id ], Article.full_text_search_for("　インタラクション \t ブラウザ　ブラウザ　").pluck(:id)
  end

  test "한 단어만 있는 문서는 일본어 AND 검색에 포함하지 않는다" do
    assert_empty Article.full_text_search_for("ブラウザ インタラクション データベース")
  end

  test "혼합 검색은 tsearch가 가나를 버려도 모든 검색어를 요구한다" do
    assert_equal [ @both.id ], Article.full_text_search_for("Ruby ブラウザ").pluck(:id)
    assert_empty Article.full_text_search_for("performance ブラウザ")
  end

  test "일본어 단일 검색어의 부분 일치를 유지한다" do
    assert_equal [ @both.id, @browser_only.id ].sort, Article.full_text_search_for("ブラウザ").pluck(:id).sort
  end

  test "영어 검색은 대소문자와 기존 websearch OR 문법을 유지한다" do
    assert_equal [ @english.id ], Article.full_text_search_for("RUBY performance").pluck(:id)
    assert_equal [ @both.id, @english.id ].sort, Article.full_text_search_for("Ruby OR performance").pluck(:id).sort
    assert_equal [ @both.id ], Article.full_text_search_for("Ruby -performance").ids
    assert_empty Article.full_text_search_for('"Ruby testing"')
    assert_not_includes Article.full_text_search_for("Ruby OR performance").to_sql, "LIKE"
  end

  test "한국어 검색은 형태소 기반 다중 검색을 유지한다" do
    assert_equal [ @korean.id ], Article.full_text_search_for("성능 테스트").pluck(:id)
    assert_empty Article.full_text_search_for("성능 데이터베이스")
  end

  test "기술명 경계는 C 계열과 Java 계열을 구별한다" do
    examples = { "C" => @both, "C++" => @browser_only, "C#" => @interaction_only,
                 "Java" => @english, "JavaScript" => @korean }
    examples.each { |name, article| index_article(article, "(#{name}) programming") }

    examples.each do |name, article|
      assert_equal [ article.id ], Article.full_text_search_for(name.downcase).ids, name
    end
    assert_equal [ @browser_only.id ], Article.full_text_search_for("C++ programming").ids
  end

  test "기술명 그룹의 모든 표기로 다른 표기의 문서도 검색한다" do
    groups = [ [ "Solid Cable", "SolidCable" ], [ "Active Record", "ActiveRecord" ],
               [ "Node.js", "NodeJS", "Node JS" ], %w[Ruby 루비], [ "Rails", "레일즈", "Ruby on Rails", "RoR" ],
               %w[PostgreSQL Postgres 포스트그레스], %w[JavaScript JS 자바스크립트] ]
    groups.each do |names|
      PgSearch::Document.delete_all
      records = [ @both, @browser_only, @interaction_only, @english, @korean ].first(names.size)
      records.zip(names).each { |article, name| index_article(article, "(#{name}) 소개") }

      names.each do |name|
        assert_equal records.map(&:id).sort, Article.full_text_search_for(name.upcase).ids.sort, name
      end
    end
  end

  test "다단어 기술명은 하나의 개념이며 다른 단어와 AND로 묶인다" do
    index_article(@both, "NodeJS 성능")
    index_article(@browser_only, "Node server and JS 성능")
    index_article(@interaction_only, "Node.js 설치")
    index_article(@english, "NodeXjs 성능")

    assert_equal [ @both.id ], Article.full_text_search_for("Node　 JS 성능").ids
    assert_equal [ @both.id ], Article.full_text_search_for("Node.js NodeJS 성능").ids
    assert_equal Articles::SearchAliases.concepts([ "Rails" ]), Articles::SearchAliases.concepts(%w[Ruby on Rails RoR Rails])
  end

  test "두 기술명의 별칭은 각각 OR로 확장하고 개념 사이는 AND로 유지한다" do
    index_article(@both, "레일즈 Postgres")
    index_article(@browser_only, "Rails only")
    index_article(@interaction_only, "PostgreSQL only")
    index_article(@english, "RoR 포스트그레스")

    assert_equal [ @both.id, @english.id ].sort, Article.full_text_search_for("Ruby on Rails PostgreSQL").ids.sort
    assert_equal [ @both.id, @english.id ].sort, Article.full_text_search_for("포스트그레스 RoR 레일즈").ids.sort
  end

  test "약어는 단어 중간이나 다른 기술명의 일부와 일치하지 않는다" do
    index_article(@both, "error JSON jsdom Node.js Node   JS")
    index_article(@browser_only, "JS와 도구")
    index_article(@interaction_only, "RoR 개발")
    index_article(@english, "Grails")

    assert_equal [ @browser_only.id ], Article.full_text_search_for("JS").ids
    # error·Grails는 제외된다. setup의 @korean("레일스 성능…")은 문장 안에서 레일+스로 분절돼
    # 단독 질의 레일스(레+일스)와 맞지 않는다. 운영 데이터에서 이로 놓친 기사는 없었다(#1371).
    assert_equal [ @interaction_only.id ], Article.full_text_search_for("RoR").ids
  end

  test "별칭은 인용 구문·OR·제외 검색을 확장하지 않는다" do
    index_article(@both, "Solid Cable")
    index_article(@browser_only, "SolidCable")
    index_article(@english, "Solid Objects and Cable")

    assert_equal [ @both.id, @browser_only.id ].sort, Article.full_text_search_for("Solid Cable").ids.sort
    assert_equal [ @both.id ], Article.full_text_search_for('"Solid Cable"').ids
    assert_equal [ @browser_only.id ], Article.full_text_search_for("SolidCable OR unknownprobe").ids
    assert_equal [ @browser_only.id ], Article.full_text_search_for("SolidCable -Objects").ids
  end

  test "문서 없는 기사의 기술명 태그에도 같은 별칭을 적용한다" do
    PgSearch::Document.delete_all
    @both.tags << ActsAsTaggableOn::Tag.create!(name: "Active Record")

    assert_equal [ @both.id ], Article.full_text_search_for("ActiveRecord").ids
    assert_equal [ @both.id ], Article.full_text_search_for("ActiveRecord active record").ids
  end

  test "교차 그룹 음성·결합형 파생어 경계·구두점·별칭 순위·가나 및 semantic_ids 조합을 지킨다" do
    PgSearch::Document.delete_all
    index_article(@both, "RoR 개발 가이드")
    index_article(@browser_only, "RubyGems RailsConf 소개")
    index_article(@interaction_only, "Rails 기반 ブラウザ 테스트")
    index_article(@english, "JavaScript 레일즈 통합")
    # @both는 오래됐지만 본문 RoR이 ts_rank > 0을 받아, 태그만 있는 최신 기사 @korean(score 0)보다 앞선다.
    @both.update_columns(created_at: 2.days.ago)
    @korean.update_columns(created_at: 1.hour.ago)
    @korean.tags << ActsAsTaggableOn::Tag.create!(name: "Rails")

    assert_empty Article.full_text_search_for("Ruby")
    assert_not_includes Article.full_text_search_for("Rails").ids, @browser_only.id
    assert_equal [ @both.id, @interaction_only.id, @english.id, @korean.id ].sort,
                 Article.full_text_search_for("Ruby on Rails").ids.sort
    assert_operator Article.full_text_search_for("Rails").pluck(:id).index(@both.id), :<,
                    Article.full_text_search_for("Rails").pluck(:id).index(@korean.id)
    assert_equal [ @english.id ], Article.full_text_search_for("Rails, & (JS)").ids
    assert_equal [ @interaction_only.id ], Article.full_text_search_for("레일스 ブラウザ").ids
    # 단계 검색에서는 키워드 일치(@english)가 의미 전용(@browser_only)보다 앞선다.
    assert_equal [ @english.id, @browser_only.id ],
                 Article.tiered_search_for("JS", semantic_ids: [ @browser_only.id ]).pluck(:id)
  end

  test "한국어와 영문 일반 단어는 어절 안쪽과 맞추지 않고 대소문자 무시 단어 일치와 단어별 AND를 지킨다" do
    index_article(@both, "ActiveRecord 데이터베이스와 레코드")
    index_article(@english, "ActiveRecord")

    assert_equal [ @both.id ], Article.full_text_search_for("ACTIVERECORD 데이터베이스").ids
    assert_equal [ @both.id, @english.id ].sort, Article.full_text_search_for("activerecord").ids.sort
    assert_empty Article.full_text_search_for("이터베")
    assert_empty Article.full_text_search_for("코드")
    assert_empty Article.full_text_search_for("TIVEREC")
    assert_empty Article.full_text_search_for("activerecord 없는용어")
    assert_not_includes Article.full_text_search_for("데이터베이스").to_sql, "LIKE"
  end

  test "3자 이상 영문 일반 단어는 다른 단어 내부와 맞추지 않고 전문 검색만 쓴다" do
    index_article(@both, "RSpec matchers")
    index_article(@english, "a perspective on testing")

    assert_equal [ @both.id ], Article.full_text_search_for("rspec").ids
    assert_equal [ @both.id ], Article.tiered_search_for("rspec").pluck(:id)
    assert_not_includes Article.full_text_search_for("rspec").to_sql, "LIKE"
  end

  test "영문 LIKE 와일드카드와 역슬래시는 그대로 검색한다" do
    index_article(@both, "Ruby RubyX")
    [ "Ruby%", "Ruby_", "Ruby\\" ].each do |literal|
      index_article(@english, literal)

      assert_equal [ @english.id ], Article.full_text_search_for(literal).ids
    end
  end

  test "ASCII 2자 이하 영숫자는 부분 일치를 넓히지 않아 소음 단어를 걸러낸다" do
    index_article(@both, "Go language and AI tools")
    index_article(@english, "google algorithm maintain available")

    assert_equal [ @both.id ], Article.full_text_search_for("go").ids
    assert_equal [ @both.id ], Article.full_text_search_for("ai").ids
    assert_not_includes Article.full_text_search_for("ai").to_sql, "LIKE"
  end

  test "순수 기호 토큰은 건너뛰고 기호만 남으면 문서 후보를 비운다" do
    index_article(@english, "Ruby and Rails Hotwire testing")

    assert_equal [ @both.id, @english.id ].sort, Article.full_text_search_for("Ruby & Rails").ids.sort
    assert_equal [ @english.id ], Article.full_text_search_for("Rails / Hotwire").ids
    assert_empty Article.full_text_search_for("&")
    assert_empty Article.tiered_search_for("&")
    assert_equal [ @both.id ], Article.tiered_search_for("&", semantic_ids: [ @both.id ]).ids
    # 단계 검색에서도 `&`가 개념 수를 부풀리지 않고 앞뒤 공백을 다듬는다.
    assert_equal [ @english.id ], Article.tiered_search_for("  &  Hotwire  ").ids
    # `&` 제외로 개념이 2개(Rails, Hotwire)다. @both는 Hotwire보다 흔한 Rails만 맞아 IDF 합 절반에 못 미친다(#1369).

    assert_equal [ @english.id ], Article.tiered_search_for("  Rails & Hotwire  ").ids
  end

  test "전문 검색만 쓰는 짧은 불용어는 개념에서 빼고 불용어만 남으면 문서 후보를 비운다" do
    index_article(@english, "Ruby on Rails guide")

    assert_equal [ @english.id ], Article.full_text_search_for("Ruby on Rails guide").ids
    assert_equal [ @english.id ], Article.full_text_search_for("guide to Rails").ids
    assert_empty Article.full_text_search_for("on")
    assert_empty Article.full_text_search_for("to on")
    assert_empty Article.tiered_search_for("to on")
    assert_equal [ @both.id ], Article.tiered_search_for("to on", semantic_ids: [ @both.id ]).ids
  end

  test "3자 이상 영어 불용어도 개념에서 빼 일부 일치 기준을 채우지 않는다" do
    index_article(@english, "Rails guide")
    index_article(@both, "the quick fox and the rabbit")

    assert_equal [ "rails" ], Articles::Searchable.normalize_concepts("the Rails and")&.first&.map(&:first)
    assert_includes Article.tiered_search_for("the Rails and").pluck(:id), @english.id
    assert_not_includes Article.tiered_search_for("the Rails and").pluck(:id), @both.id
  end

  test "한글 불용어를 빼고 조사가 붙은 영문 단어는 전문 검색으로 찾는다" do
    index_article(@browser_only, "RSpec으로 테스트")

    assert_equal [ [ "rspec" ] ], Articles::Searchable.normalize_concepts("그리고 RSpec")&.first
    assert_equal [ @browser_only.id ], Article.tiered_search_for("그리고 RSpec").ids
  end

  test "괄호에 붙은 OR도 PostgreSQL websearch처럼 OR 연산자로 처리한다" do
    expected = [ @both.id, @english.id ].sort

    assert_equal expected, Article.full_text_search_for("Ruby OR(performance)").ids.sort
    assert_equal expected, Article.full_text_search_for("Ruby(OR)performance").ids.sort
    assert_equal [ @english.id ], Article.full_text_search_for("RUBY performance").ids
  end

  test "비-가나 일반 질의도 중복 제거 전 열 단어 상한을 적용하고 초과 시 semantic_ids만 유지한다" do
    words = %w[alpha beta gamma delta epsilon zeta eta theta iota kappa]
    index_article(@both, "#{words.join(" ")} ActiveRecord")
    PgSearch::Document.where(searchable: @english).delete_all

    assert_equal [ @both.id ], Article.full_text_search_for(words.join(" ")).ids
    assert_empty Article.full_text_search_for((words + [ "lambda" ]).join(" "))
    assert_empty Article.tiered_search_for((words + [ "lambda" ]).join(" "))
    assert_equal [ @english.id ],
                 Article.tiered_search_for((words + [ "lambda" ]).join(" "), semantic_ids: [ @english.id ]).ids
    assert_equal [ @both.id, @english.id ],
                 Article.tiered_search_for("activerecord", semantic_ids: [ @english.id ]).pluck(:id)
  end

  test "따옴표나 OR 같은 명시적 websearch 문법은 websearch_to_tsquery에 그대로 위임한다" do
    index_article(@both, "C programming")
    index_article(@browser_only, "C++ templates")

    assert_equal [ @both.id, @browser_only.id ].sort, Article.full_text_search_for('"C++"').ids.sort
  end

  test "검색 문서 없이도 태그 연결과 이름 변경 및 삭제를 바로 반영한다" do
    PgSearch::Document.where(searchable: @both).delete_all
    tag = ActsAsTaggableOn::Tag.create!(name: "SearchTagProbe")
    @both.tags << tag

    assert_equal [ @both.id ], Article.full_text_search_for("searchtagprobe").ids
    assert_empty Article.full_text_search_for("searchtagprobe -excluded")
    tag.update!(name: "RevisedTagProbe")

    assert_empty Article.full_text_search_for("SearchTagProbe")
    assert_equal [ @both.id ], Article.full_text_search_for("RevisedTagProbe").ids
    @both.tags.delete(tag)

    assert_empty Article.full_text_search_for("RevisedTagProbe")
  end

  test "불용어를 뺀 뒤에도 질의 전체 태그로 문서가 없는 기사를 찾는다" do
    term = "the Rails and"
    PgSearch::Document.delete_by(searchable: @both)
    @both.tags << ActsAsTaggableOn::Tag.create!(name: term)

    assert_includes Article.full_text_search_for(term).ids, @both.id
    assert_includes Article.tiered_search_for(term).ids, @both.id
  end

  test "다른 태그 문맥과 다른 모델의 연결은 기사 검색에 섞이지 않는다" do
    tag = ActsAsTaggableOn::Tag.create!(name: "OtherTagContextProbe")
    ActsAsTaggableOn::Tagging.insert_all!([
      { tag_id: tag.id, taggable_id: @both.id, taggable_type: "Article", context: "topics" },
      { tag_id: tag.id, taggable_id: @both.id, taggable_type: "Post", context: "tags" }
    ])

    assert_empty Article.full_text_search_for(tag.name)
  end

  test "본문과 태그가 겹쳐도 한 건이고 태그만 맞는 미확정·삭제 기사는 제외한다" do
    term = "TagVisibilityProbe"
    index_article(@both, term)
    @browser_only.update_columns(title_ko: nil)
    @interaction_only.update_columns(deleted_at: Time.current)
    tag = ActsAsTaggableOn::Tag.create!(name: term)
    [ @both, @browser_only, @interaction_only ].each { |article| article.tags << tag }

    assert_equal [ @both.id ], Article.kept.confirmed.full_text_search_for(term).ids
    assert_equal [ @both.id ], Article.kept.confirmed.tiered_search_for(term, semantic_ids: [ @both.id ]).ids
  end

  test "빈 검색어는 결과를 반환하지 않는다" do
    [ nil, "", " \t　 " ].each do |query|
      assert_empty Article.full_text_search_for(query)
    end
  end

  test "일본어 LIKE 검색은 와일드카드를 문자 그대로 처리한다" do
    [ "ブラウザ%", "ブラウザ_", "ブラウザ\\" ].each do |query|
      index_article(@browser_only, "#{query} インタラクション")

      assert_equal [ @browser_only.id ], Article.full_text_search_for("#{query} インタラクション").pluck(:id)
    end
  end

  # 원문 content LIKE는 운영에서 bigm 인덱스를 타지 않고 순차 스캔했다. 모든 부분 일치는 lower(content) 인덱스를 쓴다.
  test "가나·기호 부분 일치도 lower(content) LIKE를 쓴다" do
    [ "ブラウザ", "100%" ].each do |query|
      sql = Article.full_text_search_for(query).to_sql

      assert_includes sql, "lower(content) LIKE"
      assert_no_match(/(?<!lower\()content LIKE/, sql)
    end
  end

  # 영문 경로처럼 비라틴 대소문자(전각 영문 등)도 대소문자를 무시하고 맞춘다.
  test "전각 영문 부분 일치는 대소문자를 무시한다" do
    index_article(@browser_only, "ＲＵＢＹＧＥＭＳ ブラウザ")

    assert_includes Article.full_text_search_for("ｒｕｂｙｇｅ").ids, @browser_only.id
  end

  test "SQL 구문이 섞인 검색어는 결과 범위를 넓히지 않는다" do
    assert_empty Article.full_text_search_for("ブラウザ '); SELECT 1; --")
  end

  test "일본어 검색은 중복 제거 전 입력 토큰 열 개까지 허용하고 초과 시 semantic_ids만 유지한다" do
    words = %w[ブラウザ インタラクション テスト コード データ サーバー クライアント メモリ キャッシュ パフォーマンス]
    index_article(@both, words.reverse.join("・"))

    assert_equal [ @both.id ], Article.full_text_search_for("　#{words.join(" ")}　").pluck(:id)
    assert_equal [ @both.id, @browser_only.id ].sort, Article.full_text_search_for(([ "ブラウザ" ] * 10).join(" ")).pluck(:id).sort
    assert_empty Article.full_text_search_for((words + [ "ブラウザ" ]).join(" "))
    assert_empty Article.full_text_search_for((words + [ "ネットワーク" ]).join(" "))
    assert_empty Article.tiered_search_for((words + [ "ブラウザ" ]).join(" "))
    assert_equal [ @browser_only.id, @both.id ],
                 Article.tiered_search_for((words + [ "ブラウザ" ]).join(" "), semantic_ids: [ @browser_only.id, @both.id ]).pluck(:id)
  end

  test "복수 문서의 엄격한 검색은 MAX(ts_rank), 단계별 검색의 본문 동점은 발행일을 사용한다" do
    term = "maxrankprobe"
    # full_text_search_for는 MAX(ts_rank)를, tiered_search_for의 본문 동점은 published_at DESC NULLS LAST를 검증한다.
    @both.update_columns(created_at: 3.days.ago, published_at: 2.days.ago)
    @browser_only.update_columns(created_at: 2.days.ago, published_at: 1.day.ago)
    @interaction_only.update_columns(created_at: 1.day.ago, published_at: 3.days.ago)
    PgSearch::Document.delete_all
    PgSearch::Document.insert_all!([
      # 첫 문서는 낮은 점수, 두 번째 문서는 가장 높은 점수 → 첫 행 기준이 아니라 MAX라면 1위.
      { searchable_type: "Article", searchable_id: @both.id, content: "#{term} filler1 filler2 filler3 filler4 filler5" },
      { searchable_type: "Article", searchable_id: @both.id, content: "#{term} #{term} #{term} #{term}" },
      # 단일 문서 중간 점수.
      { searchable_type: "Article", searchable_id: @browser_only.id, content: "#{term} #{term}" },
      # 낮은 점수 문서 2개 → SUM이라면 @browser_only를 넘길 수 있지만 MAX라면 최하위.
      { searchable_type: "Article", searchable_id: @interaction_only.id, content: "#{term} noise1 noise2 noise3" },
      { searchable_type: "Article", searchable_id: @interaction_only.id, content: "#{term} noise4 noise5 noise6" }
    ])
    PgSearch::Document.where(searchable_type: "Article")
                      .update_all("tsvector_content_tsearch = to_tsvector('korean', content)")

    assert_equal [ @both.id, @browser_only.id, @interaction_only.id ], Article.full_text_search_for(term).ids
    assert_equal [ @browser_only.id, @both.id, @interaction_only.id, @english.id ],
                 Article.tiered_search_for(term, semantic_ids: [ @english.id ]).pluck(:id)
    assert_equal 4, Article.order(created_at: :desc).tiered_search_for(term, semantic_ids: [ @english.id ]).count(:all)
  end

  private

  def index_article(article, content)
    document = PgSearch::Document.find_or_initialize_by(searchable: article)
    document.update!(content: content)
    # schema.rb를 로드한 테스트 DB에는 운영의 tsvector 갱신 트리거가 없으므로 같은 사전으로 채운다.
    PgSearch::Document.where(id: document.id).update_all("tsvector_content_tsearch = to_tsvector('korean', content)")
  end
end
