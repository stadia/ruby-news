# frozen_string_literal: true

require "test_helper"

class Articles::SearchAliasesTest < ActiveSupport::TestCase
  test "사전의 모든 별칭 표기는 그룹 간 중복 없이 유일하다" do
    all_names = Articles::SearchAliases::GROUPS.flatten

    assert_equal all_names.uniq, all_names
    assert_equal all_names.size, Articles::SearchAliases::BY_WORDS.size
  end

  test "가장 긴 표기부터 소비하고 반복 별칭은 한 개념으로 축약한다" do
    rails = Articles::SearchAliases.concepts([ "Rails" ])

    assert_equal rails, Articles::SearchAliases.concepts(%w[Ruby on Rails RoR 레일스 레일즈 Rails])
    assert_equal [ %w[ruby 루비], [ "rails", "레일즈", "레일스", "ruby on rails", "ror" ] ],
                 Articles::SearchAliases.concepts(%w[Ruby Rails])
  end

  test "앞뒤 문장 구두점이 붙은 별칭도 인식하고 기술명 기호와 내부 점은 보존한다" do
    assert_equal Articles::SearchAliases.concepts([ "Rails" ]), Articles::SearchAliases.concepts([ "Rails," ])
    assert_equal Articles::SearchAliases.concepts([ "JS" ]), Articles::SearchAliases.concepts([ "(JS)" ])
    assert_equal Articles::SearchAliases.concepts([ "Node.js" ]), Articles::SearchAliases.concepts([ "Node.js," ])
    assert_equal [ [ "c++" ], [ "c#" ] ], Articles::SearchAliases.concepts(%w[C++ C#])
  end

  test "매칭 표기에서는 중복 다단어 표기를 제외하고 경계 패턴은 사전에 둔다" do
    rails = Articles::SearchAliases.concepts([ "Rails" ]).first

    assert_includes rails, "ruby on rails"
    assert_not_includes Articles::SearchAliases.match_names(rails), "ruby on rails"
    assert_not_nil Articles::SearchAliases.boundary_pattern("js")
    assert_nil Articles::SearchAliases.boundary_pattern("rails")
  end
end
