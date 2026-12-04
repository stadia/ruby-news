# frozen_string_literal: true

require "test_helper"

class Articles::SimilarTest < ActiveSupport::TestCase
  DIMENSIONS = 3072 # articles.embedding halfvec(3072)

  def unit_vector(index)
    Array.new(DIMENSIONS, 0.0).tap { |v| v[index] = 1.0 }
  end

  test "임베딩이 없으면 빈 결과를 돌려준다" do
    article = articles(:ruby_article)
    article.update_column(:embedding, nil)

    assert_empty Articles::Similar.for(article)
  end

  test "자기 자신과 삭제·미확인 기사를 빼고 가까운 순으로 돌려준다" do
    source = articles(:ruby_article)
    near = articles(:youtube_ruby_talk)
    deleted = articles(:deleted_article)
    source.update_column(:embedding, unit_vector(0))
    unconfirmed = articles(:korean_content_article)
    # confirmed 스코프(slug·title_ko 필수)를 통과시킨다
    near.update_columns(embedding: unit_vector(0), title_ko: "가까운 기사")
    unconfirmed.update_columns(embedding: unit_vector(0), title_ko: nil)
    deleted.update_column(:embedding, unit_vector(0))

    result = Articles::Similar.for(source)

    assert_equal near, result.first
    refute_includes result, source
    refute_includes result, deleted
    refute_includes result, unconfirmed
  end

  test "기본 한도(4개)와 지정한 limit 개수까지만 돌려준다" do
    source = articles(:ruby_article)
    source.update_column(:embedding, unit_vector(0))
    # 후보가 기본 한도(4)를 넘도록 5개 이상 확보한다.
    now = Time.current
    5.times do |i|
      # 콜백의 외부 URL 조회를 피하려고 insert!로 confirmed 조건(slug·title_ko)을 만족하는 후보 5건을 넣는다.
      Article.insert!({
        title: "Similar #{i}",
        title_ko: "유사 기사 #{i}",
        slug: "similar-#{i}",
        url: "https://example.com/similar-#{i}",
        origin_url: "https://example.com/similar-#{i}",
        site_id: sites(:ruby_weekly).id,
        user_id: users(:john).id,
        embedding: "[#{unit_vector(1).join(',')}]",
        created_at: now,
        updated_at: now
      })
    end

    assert_equal Articles::Similar::DEFAULT_LIMIT, Articles::Similar.for(source).to_a.size
    assert_equal 1, Articles::Similar.for(source, limit: 1).to_a.size
  end
end
