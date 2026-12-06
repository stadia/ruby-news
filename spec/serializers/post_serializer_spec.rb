# frozen_string_literal: true

require 'rails_helper'

RSpec.describe PostSerializer do
  fixtures :users, :fedipub_actors, :articles, :sites

  def minimal_post(overrides = {})
    Post.create!(
      body: '테스트 포스트입니다.',
      user: users(:john),
      **overrides
    )
  end

  it 'media_attachments를 그대로 직렬화한다' do
    post = minimal_post(
      media_attachments: [
        { 'url' => 'https://example.com/a.jpg', 'mediaType' => 'image/jpeg', 'name' => '대체 텍스트' }
      ]
    )

    json = JSON.parse(PostSerializer.new(post).serialize)

    expect(json['media_attachments']).to eq(
      [ { 'url' => 'https://example.com/a.jpg', 'mediaType' => 'image/jpeg', 'name' => '대체 텍스트' } ]
    )
  end

  it 'slug가 비어 있는 옛 글은 id를 slug로 낸다(SPA는 slug를 문자열로 읽는다)' do
    parent = minimal_post
    parent.update_column(:slug, nil)
    reply = minimal_post(parent:)
    reply.update_column(:slug, nil)

    json = JSON.parse(PostSerializer.new(reply.reload).serialize)

    expect(json['slug']).to eq(reply.id.to_s)
    expect(json['parent_slug']).to eq(parent.id.to_s)
  end

  it '첨부가 없으면 빈 배열을 직렬화한다' do
    post = minimal_post

    json = JSON.parse(PostSerializer.new(post).serialize)

    expect(json['media_attachments']).to eq([])
  end

  it '작성자 name이 빈 문자열이면 username으로 대체한다' do
    user = users(:john)
    user.update!(name: '')
    parent = minimal_post(user:)
    reply = minimal_post(user: users(:jane), parent:)

    json = JSON.parse(PostSerializer.new(reply).serialize)

    expect(JSON.parse(PostSerializer.new(parent).serialize)['author_name']).to eq(user.username)
    expect(json['parent_author_name']).to eq(user.username)
  end

  it '연결된 기사의 slug가 비어 있으면 id(to_param)로 대체한다' do
    article = articles(:ruby_article)
    article.update_column(:slug, nil)
    post = minimal_post(article:)

    json = JSON.parse(PostSerializer.new(post).serialize)

    expect(json['article_slug']).to eq(article.id.to_s)
    expect(json['article']).to eq('slug' => article.id.to_s, 'title' => article.display_title)
  end
end
