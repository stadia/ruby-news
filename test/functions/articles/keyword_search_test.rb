# frozen_string_literal: true

require "test_helper"

# 개념 하나를 기사 필드에서 찾는 BM25 매칭.
class Articles::KeywordSearchTest < ActiveSupport::TestCase
  include ArticleSearchTexts
  include SearchCorpusPadding

  setup do
    clear_search_texts
    @first, @second, @third, @fourth, @fifth =
      articles(:ruby_article, :similar_article, :site_only_article, :youtube_ruby_talk, :korean_content_article)
  end

  test "한국어는 조사를 떼고 찾되 다른 단어의 일부와는 맞지 않는다" do
    @first.update_columns(body: "캐시로 성능을 높인다")
    @second.update_columns(body: "레코드를 저장한다")

    assert_equal [ @first ], match("성능")
    assert_empty match("코드")
  end

  test "영어는 어간으로 찾되 다른 단어의 일부와는 맞지 않는다" do
    @first.update_columns(body: "Testing in Ruby")
    @second.update_columns(body: "A new perspective")

    assert_equal [ @first ], match("test")
    assert_empty match("rspec")
  end

  test "기술명은 기호와 경계를 지켜 각자 자기 기사만 찾는다" do
    names = %w[C C++ C# Java JavaScript]
    [ @first, @second, @third, @fourth, @fifth ].zip(names) { |article, name| article.update_columns(body: "(#{name}) 개발") }

    [ @first, @second, @third, @fourth, @fifth ].zip(names) { |article, name| assert_equal [ article ], match(name.downcase), name }
  end

  test "버전은 하위 버전과 맞고 다른 버전의 일부와는 맞지 않는다" do
    @first.update_columns(body: "Ruby 4.0.10 보안")
    @second.update_columns(body: "Ruby 3.4.0 출시")
    @third.update_columns(body: "값은 4.05다")
    @fourth.update_columns(body: "Ruby 4.0의 변화")

    assert_equal [ @first, @fourth ].sort_by(&:id), match("4.0").sort_by(&:id)
  end

  test "일본어는 단어 일부로도 찾는다" do
    @first.update_columns(title_ja: "ブラウザーのパフォーマンスを改善")

    assert_equal [ @first ], match("パフォ")
    assert_equal [ @first ], match("改善")
    assert_empty match("データベース")
  end

  test "밑줄이나 점이 든 이름은 통째로 찾는다" do
    @first.update_columns(body: "claude_code 설정")
    @second.update_columns(body: "claude 그리고 code")

    assert_equal [ @first ], match("claude_code")
  end

  test "별칭 그룹은 어느 표기로 쓴 기사도 찾는다" do
    @first.update_columns(body: "레일즈 소개")
    @second.update_columns(body: "Rails 소개")

    assert_equal [ @first, @second ].sort_by(&:id), match(*concept("rails")).sort_by(&:id)
  end

  test "JS는 Node JS·Node.js·JSON과 맞지 않는다" do
    @first.update_columns(body: "JS와 도구")
    @second.update_columns(body: "Node JS JSON Node.js")

    assert_equal [ @first ], match(*concept("js"))
  end

  test "같은 단어면 제목에 있는 기사의 점수가 더 높다" do
    @first.update_columns(body: "캐시")
    @second.update_columns(title: "캐시")

    scores = Articles::KeywordSearch.match(Article.all, [ "캐시" ])
                                    .pluck(:id, Arel.sql("pdb.score(articles)")).to_h

    assert_operator scores.fetch(@second.id), :>, scores.fetch(@first.id)
  end

  test "호출자 범위 밖의 기사는 찾지 않는다" do
    [ @first, @second ].each { it.update_columns(body: "캐시") }

    assert_equal [ @first ], Articles::KeywordSearch.match(Article.where(id: @first.id), [ "캐시" ]).to_a
  end

  test "질의 문법 문자가 들어 있어도 예외를 내지 않는다" do
    [ "title:(", "a\\", "*", "'; --", "\"ruby", "%", "_", "+", "&&", "?", "$1", "「」" ].each do |word|
      assert_nothing_raised { match(word) }
    end
  end

  test "불용어만 고른다" do
    assert_equal %w[on to 그리고], Articles::KeywordSearch.stopwords(%w[on rails to 성능 그리고])
    assert_empty Articles::KeywordSearch.stopwords([])
  end

  test "한국어 단어 끝의 조사와 어미를 뗀다" do
    words = %w[앱을 에이전트가 관리하게 개선했다 rails에서 레일즈의 앱에서의]

    assert_equal %w[앱 에이전트 관리 개선 rails 레일즈 앱], Articles::KoreanEndings.strip(words)
  end

  test "거의 늘 붙어 나오는 끝 글자는 명사의 일부로 남기고 조사만 뗀다" do
    ids = pad_search_corpus(10).rows.flatten
    index_articles(ids, "마이크로 서비스와 쇼피파이 그리고 믹스인. 성능이 좋다")
    index_articles(ids.first(5), "마이크로 서비스와 쇼피파이 그리고 믹스인. 성능 개선")

    assert_equal %w[마이크로 쇼피파이 믹스인 성능], Articles::KoreanEndings.strip(%w[마이크로 쇼피파이 믹스인 성능이])
    assert_equal %w[마이크로], Articles::KoreanEndings.strip(%w[마이크로는])
    assert_equal %w[AI 루비 레일즈], Articles::KoreanEndings.strip(%w[AI로 루비로 레일즈로])
  end

  test "명사 끝 글자 판별은 0.7 비율과 최소 10건 경계를 지킨다" do
    ids = pad_search_corpus(10).rows.flatten
    # 마이크로 7/10(0.70, 남김), 믹스인 6/10(0.60, 뗌), 쇼피파이 9/9(10건 미만, 뗌)
    index_articles(ids[0, 6], "마이크로 믹스인 쇼피파이")
    index_articles([ ids[6] ], "마이크로 믹스 쇼피파이")
    index_articles(ids[7, 2], "마이크 믹스 쇼피파이")
    index_articles([ ids[9] ], "마이크 믹스")

    assert_equal %w[마이크로 믹스 쇼피파], Articles::KoreanEndings.strip(%w[마이크로 믹스인 쇼피파이])
  end

  test "마이크로와 이란은 검색이 실제 결과에서 대상 기사만 포함한다" do
    ids = pad_search_corpus(10).rows.flatten
    index_articles(ids, "마이크로 서비스 아키텍처")
    mike_only = @first.tap { it.update_columns(body: "마이크 성능 테스트", title_ko: "마이크 기사", deleted_at: nil) }
    iran = @second.tap { it.update_columns(body: "이란 개발자 커뮤니티", title_ko: "이란 기사", deleted_at: nil) }

    micro_hits = Article.kept.confirmed.tiered_search_for("마이크로").ids
    iran_hits = Article.kept.confirmed.tiered_search_for("이란은").ids

    assert_not_includes micro_hits, mike_only.id
    assert_includes micro_hits, ids.first
    assert_includes iran_hits, iran.id
  end

  test "조사와 표기가 같은 명사(이란)는 남기고 겹조사와 접미 동사만 있는 단어는 버린다" do
    assert_equal %w[이란], Articles::KoreanEndings.strip(%w[이란은])
    assert_equal [ [ [ "이란" ] ], "이란은" ], Articles::Searchable.normalize_concepts("이란은")
    assert_empty Articles::KoreanEndings.strip(%w[하는 까지는 까지도 부터는 보다는 으로는 에게는 조차도 에서는])
  end

  test "질문의 술어는 다른 단어가 있을 때만 버리고 하다가 붙은 명사와 복합 동사는 남긴다" do
    assert_equal %w[응답 시간], Articles::KoreanEndings.strip(%w[응답 시간을 줄이려면])
    assert_equal %w[서버 배포], Articles::KoreanEndings.strip(%w[서버를 배포하려면])
    assert_equal %w[컨테이너 배포시키], Articles::KoreanEndings.strip(%w[컨테이너를 배포시키려면])
    assert_equal %w[줄이], Articles::KoreanEndings.strip(%w[줄이려면])
    assert_equal %w[줄이], Articles::KoreanEndings.strip(%w[하는 줄이려면])
    assert_equal %w[성능 줄이], Articles::KoreanEndings.strip(%w[성능 줄이려면], drop_predicates: false)
  end

  test "불용어와 술어만 있는 질의는 술어 어간을 복원하고 Ruby on Rails 별칭은 유지한다" do
    assert_equal [ [ [ "줄이" ] ], "on 줄이려면" ], Articles::Searchable.normalize_concepts("on 줄이려면")
    assert_equal [ [ [ "줄이" ] ], "how to 줄이려면" ], Articles::Searchable.normalize_concepts("how to 줄이려면")
    assert_equal [ [ Articles::SearchAliases::GROUPS.find { it.include?("rails") } ], "ruby on rails" ],
      Articles::Searchable.normalize_concepts("Ruby on Rails")
  end

  test "복수·인용·연결 어미도 떼고 명사 끝 글자는 떼지 않는다" do
    assert_equal %w[에이전트 개발자 쿼리 서버 배포 커버리지 웨어],
                 Articles::KoreanEndings.strip(%w[에이전트들이 개발자들을 쿼리라고 서버인데 배포하세요 커버리지 웨어])
  end

  test "조사와 어미만으로 된 단어는 버리고 한 글자 단어와 명사는 그대로 둔다" do
    assert_equal %w[고 회의 정의 속도 크기 마이그레이션 C++ 4.0 ブラウザ],
                 Articles::KoreanEndings.strip(%w[하는 고 회의 정의 속도 크기 마이그레이션 C++ 4.0 ブラウザ 하기])
    assert_empty Articles::KoreanEndings.strip([])
  end

  private

  def match(*names) = Articles::KeywordSearch.match(Article.all, names).to_a

  def concept(word) = Articles::SearchAliases.concepts([ word ]).fetch(0)
end
