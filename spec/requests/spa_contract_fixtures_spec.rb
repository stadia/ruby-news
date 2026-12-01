# frozen_string_literal: true

require 'rails_helper'

# SPA 계약 fixture(web/contract/*.json)를 실제 API 응답으로 다시 만든다.
# 평소에는 건너뛴다. API 응답 모양을 바꾼 PR에서 실행해 fixture를 함께 커밋한다:
#   SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb
# id·생성 시각은 실행마다 달라진다. 카드 날짜는 web/tests 단언에 맞춰 published_at을 고정한다.
RSpec.describe 'SPA 계약 fixture 생성', type: :request do
  fixtures :articles, :users, :sites, :fedipub_actors

  before { skip 'SPA_CONTRACT_WRITE=1일 때만 실행한다' unless ENV['SPA_CONTRACT_WRITE'] }

  def capture(name, path)
    get path, headers: { 'Accept' => 'application/json' }
    Rails.root.join('web/contract', "#{name}.json").write("#{JSON.pretty_generate(response.parsed_body)}\n")
  end

  it 'web/contract에 응답을 쓴다' do
    article = articles(:ruby_article)
    # web/tests/web.rs가 카드 날짜(2026년 11월 29일)를 단언하므로 고정한다.
    article.update_columns(summary_body: "## 성능 향상\n\nYJIT 개선", published_at: Time.zone.parse('2026-11-29 12:00'))
    vector = Array.new(3072, 0.0).tap { |v| v[0] = 1.0 }
    article.update_column(:embedding, vector)
    articles(:youtube_ruby_talk).update_columns(embedding: vector, title_ko: '유사 기사')
    # 상세 fixture에 thumbnail_url·thumbnail_card_url이 나오게 1x1 PNG를 붙인다.
    png = Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==')
    article.thumbnail.attach(io: StringIO.new(png), filename: 'thumb.png', content_type: 'image/png')
    root = Post.create!(body: '<p>루트 댓글</p>', user: users(:john), article:, post_type: :comment)
    Post.create!(body: '<p>답글</p>', user: users(:jane), article:, post_type: :comment, parent: root)

    capture 'articles_index', '/api/v1/articles'
    capture 'article_show', "/api/v1/articles/#{article.slug}"
    capture 'article_similar', "/api/v1/articles/#{article.slug}/similar"
    capture 'article_posts', "/api/v1/articles/#{article.slug}/posts"
    capture 'meta_article', "/api/v1/meta?path=/articles/#{article.slug}"
    capture 'error_not_found', '/api/v1/articles/no-such-article'
  end
end
