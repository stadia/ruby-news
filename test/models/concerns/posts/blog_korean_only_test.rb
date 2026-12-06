# frozen_string_literal: true

require "test_helper"

class Posts::BlogKoreanOnlyTest < ActiveSupport::TestCase
  test "korean_only_blog?는 비블로그 글에는 항상 false를 반환한다" do
    short_post = Post.new(body: "<p>한국어 단문</p>", post_type: :short)

    assert_not short_post.korean_only_blog?
  end

  test "korean_only_blog?는 한글이 있고 일본어 가나가 없는 블로그 글에만 true를 반환한다" do
    title_only = Post.new(title: "Ruby <한국어>", body: "<p>English body</p>", post_type: :blog)
    body_only = Post.new(title: "Ruby Meetup", body: "<p>오프라인 모임</p>", post_type: :blog)
    with_symbols = Post.new(title: "루비・레일즈ー모임", body: "<p>안내</p>", post_type: :blog)
    mixed_kana = Post.new(title: "한국어와 ありがとう", body: "<p>혼합</p>", post_type: :blog)
    japanese = Post.new(title: "Ruby 3.4の新機能", body: "<p>日本語です</p>", post_type: :blog)
    english = Post.new(title: "Ruby News", body: "<p>English only</p>", post_type: :blog)

    assert_predicate title_only, :korean_only_blog?
    assert_predicate body_only, :korean_only_blog?
    assert_predicate with_symbols, :korean_only_blog?
    assert_not mixed_kana.korean_only_blog?
    assert_not japanese.korean_only_blog?
    assert_not english.korean_only_blog?
  end
end
