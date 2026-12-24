# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../support/api_snapshots'
require_relative '../../../support/post_schema'

RSpec.describe 'User blog posts', type: :request do
  include ApiSnapshots

  fixtures :users, :fedipub_actors

  let(:blog) { Post.published_blog.find_by!(slug: 'api-blog-thread') }

  path '/api/v1/users/{username}/blog/{slug}' do
    get '블로그 스레드 조회' do
      tags 'Posts'
      description <<~DESC
        회원의 블로그 글과 그 스레드를 반환합니다. 응답 모양은 글 스레드 조회와 같고 canonical_slug가 더해집니다.
        대소문자·유니코드 정규화가 다른 slug도 같은 글을 찾습니다. SPA는 canonical_slug로 주소를 바꿉니다.
      DESC
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] }, {} ]
      parameter name: :username, in: :path, type: :string, required: true, description: '작성자 username'
      parameter name: :slug, in: :path, type: :string, required: true, description: '블로그 slug'

      response '200', '블로그 스레드 반환 성공' do
        schema PostSchema::THREAD.merge(
          properties: PostSchema::THREAD[:properties].merge(canonical_slug: { type: :string, description: '표준 slug' }),
          required: PostSchema::THREAD[:required] + %w[canonical_slug]
        )

        let(:username) { 'john' }
        let(:slug) { blog.slug.upcase }
        before { load_api_state('get_api_v1_users_username_blog_slug_thread') }

        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['canonical_slug']).to eq(blog.slug)
          expect(body['root']).to include('title' => '긴 글 제목', 'summary' => blog.blog_summary,
                                          'permalink' => "/@john/blog/#{blog.slug}",
                                          'body_html' => ActionController::Base.helpers.sanitize(blog.body, scrubber: BlogBody::SCRUBBER))
          expect_api_snapshot(response, 'get_api_v1_users_username_blog_slug_thread')
        end
      end

      response '404', '없는 사용자' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        let(:username) { 'no-such-user' }
        let(:slug) { blog.slug }
        before { load_api_state('get_api_v1_users_username_blog_slug_not_found') }

        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_users_username_blog_slug_not_found') }
      end
    end
  end
end
