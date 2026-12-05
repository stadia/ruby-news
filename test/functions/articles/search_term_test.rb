# frozen_string_literal: true

require "test_helper"

class Articles::SearchTermTest < ActiveSupport::TestCase
  test "앞뒤 공백을 다듬는다" do
    assert_equal "ruby", Articles::SearchTerm.normalize("  ruby  ")
  end

  test "공백뿐이거나 nil이면 nil이다" do
    assert_nil Articles::SearchTerm.normalize("   ")
    assert_nil Articles::SearchTerm.normalize(nil)
  end

  test "문자열이 아닌 값은 검색어가 아니다" do
    assert_nil Articles::SearchTerm.normalize([ "ruby" ])
    assert_nil Articles::SearchTerm.normalize({ "a" => "ruby" })
  end

  test "MAX_LENGTH자로 자른다" do
    assert_equal 100, Articles::SearchTerm::MAX_LENGTH
    assert_equal "a" * 100, Articles::SearchTerm.normalize("a" * 101)
  end
end
