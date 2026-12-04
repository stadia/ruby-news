# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'API V1 Sidebar', type: :request do
  fixtures :users, :tags, :articles, :sites, :fedipub_actors

  def self.sidebar_schema
    {
      type: :object,
      properties: {
        tags: { type: :array, items: { type: :string }, description: '확정 태그 이름(사용 수 많은 순, 최대 20개)' },
        recent_blog_posts: {
          type: :array,
          description: '최근 발행 블로그 글(최대 5개)',
          items: {
            type: :object,
            properties: {
              title: { type: :string },
              url: { type: :string, description: '글 퍼머링크(같은 출처 상대 경로)' },
              published_at: { type: :string, format: 'date-time', nullable: true },
              author: {
                type: :object,
                properties: {
                  name: { type: :string },
                  url: { type: :string, description: '작성자 블로그(같은 출처 상대 경로)' },
                  avatar_url: { type: :string, nullable: true }
                },
                required: %w[name url avatar_url]
              }
            },
            required: %w[title url published_at author]
          }
        }
      },
      required: %w[tags recent_blog_posts]
    }
  end

  path '/api/v1/sidebar' do
    get '목록 화면 사이드바' do
      tags 'Sidebar'
      description '기사 목록 화면(/articles, /others, /tag/{keyword})의 사이드바 데이터입니다. Rails 목록 화면의 태그·최근 블로그 글 사이드바와 같은 값입니다.'
      produces 'application/json'
      security [ {} ]

      response '200', '사이드바 반환 성공' do
        schema sidebar_schema

        let!(:blog) do
          Post.create!(title: '발행된 긴 글', body: '<p>본문</p>', user: users(:john), post_type: :blog,
                       status: :published, published_at: 2.days.ago, slug: 'lf-published')
        end

        before do
          Post.create!(title: '초안', body: '<p>초안</p>', user: users(:john), post_type: :blog, status: :draft, slug: 'lf-draft')
        end

        run_test! do |response|
          body = response.parsed_body
          expect(body['tags'].first(3)).to eq(%w[ruby rails performance])
          expect(body['tags']).not_to include(tags(:new_feature_tag).name)

          post = body['recent_blog_posts'].sole
          expect(post).to include(
            'title' => '발행된 긴 글',
            'url' => "/@#{users(:john).username}/blog/lf-published"
          )
          expect(post['author']).to include('name' => blog.author_name, 'url' => "/@#{users(:john).username}/blog")
        end
      end
    end
  end
end
