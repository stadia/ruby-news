# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../support/api_snapshots'

RSpec.describe 'Likes', type: :request do
  include ApiSnapshots

  fixtures :users, :articles, :sites, :fedipub_actors

  # Helper to get a valid JWT
  def auth_token(user)
    post api_v1_auth_login_path, params: { user: { email: user.email, password: 'password' } }, as: :json
    response.headers['Authorization']
  end

  path '/api/v1/articles/{article_id}/like' do
    post '기사 좋아요' do
      tags 'Likes'
      description '지정된 기사에 좋아요를 추가합니다. 인증이 필요합니다.'
      consumes 'application/json'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :article_id,
                in: :path,
                type: :string,
                required: true,
                description: '기사 slug'

      response '201', '좋아요 생성 성공' do
        schema type: :object,
               properties: {
                 likeable_type: { type: :string },
                 likeable_slug: { type: :string },
                 liked: { type: :boolean },
                 likes_count: { type: :integer }
               },
               required: %w[likeable_type likeable_slug liked likes_count]

        before { load_api_state('post_api_v1_articles_slug_like_created') }
        let(:article_id) { articles(:ruby_article).slug }
        let(:Authorization) { auth_token(users(:john)) }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_articles_slug_like_created') }
      end

      response '401', '인증 실패' do
        schema type: :object,
               properties: {
                 error: { type: :string }
               },
               required: %w[error]

        let(:article_id) { articles(:ruby_article).slug }
        let(:Authorization) { nil }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_articles_slug_like_unauthorized') }
      end
    end

    delete '기사 좋아요 취소' do
      tags 'Likes'
      description '지정된 기사의 좋아요를 취소합니다. 인증이 필요합니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :article_id,
                in: :path,
                type: :string,
                required: true,
                description: '기사 slug'

      response '200', '좋아요 취소 성공' do
        schema type: :object,
               properties: {
                 likeable_type: { type: :string },
                 likeable_slug: { type: :string },
                 liked: { type: :boolean },
                 likes_count: { type: :integer }
               },
               required: %w[likeable_type likeable_slug liked likes_count]

        before { load_api_state('delete_api_v1_articles_slug_like_success') }
        let(:article_id) { articles(:ruby_article).slug }
        let(:Authorization) { auth_token(users(:john)) }

        run_test! { |response| expect_api_snapshot(response, 'delete_api_v1_articles_slug_like_success') }
      end

      response '401', '인증 실패' do
        schema type: :object,
               properties: {
                 error: { type: :string }
               },
               required: %w[error]

        let(:article_id) { articles(:ruby_article).slug }
        let(:Authorization) { nil }

        run_test!
      end
    end
  end

  path '/api/v1/posts/{post_id}/like' do
    post '포스트 좋아요' do
      tags 'Likes'
      description '지정된 포스트에 좋아요를 추가합니다. 인증이 필요합니다.'
      consumes 'application/json'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :post_id,
                in: :path,
                type: :string,
                required: true,
                description: '포스트 slug'

      response '201', '좋아요 생성 성공' do
        schema type: :object,
               properties: {
                 likeable_type: { type: :string },
                 likeable_slug: { type: :string },
                 liked: { type: :boolean },
                 likes_count: { type: :integer }
               },
               required: %w[likeable_type likeable_slug liked likes_count]

        before { load_api_state('post_api_v1_posts_slug_like_created') }
        let(:post_id) { 'thread-root' }
        let(:Authorization) { auth_token(users(:john)) }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_posts_slug_like_created') }
      end

      response '401', '인증 실패' do
        schema type: :object,
               properties: {
                 error: { type: :string }
               },
               required: %w[error]

        let(:post_id) { 'nonexistent-slug' }
        let(:Authorization) { nil }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_posts_slug_like_unauthorized') }
      end
    end

    delete '포스트 좋아요 취소' do
      tags 'Likes'
      description '지정된 포스트의 좋아요를 취소합니다. 인증이 필요합니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :post_id,
                in: :path,
                type: :string,
                required: true,
                description: '포스트 slug'

      response '200', '좋아요 취소 성공' do
        schema type: :object,
               properties: {
                 likeable_type: { type: :string },
                 likeable_slug: { type: :string },
                 liked: { type: :boolean },
                 likes_count: { type: :integer }
               },
               required: %w[likeable_type likeable_slug liked likes_count]

        before { load_api_state('delete_api_v1_posts_slug_like_success') }
        let(:post_id) { 'thread-root' }
        let(:Authorization) { auth_token(users(:john)) }

        run_test! { |response| expect_api_snapshot(response, 'delete_api_v1_posts_slug_like_success') }
      end

      response '401', '인증 실패' do
        schema type: :object,
               properties: {
                 error: { type: :string }
               },
               required: %w[error]

        let(:post_id) { 'nonexistent-slug' }
        let(:Authorization) { nil }

        run_test!
      end
    end
  end

  describe '이미 좋아요가 없는 대상의 취소(멱등)' do
    let(:headers) { { 'Accept' => 'application/json', 'Authorization' => auth_token(users(:john)) } }

    it '좋아요하지 않은 기사를 취소해도 200과 liked: false를 반환한다' do
      article = articles(:ruby_article)
      delete("/api/v1/articles/#{article.slug}/like", headers:)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('likeable_slug' => article.slug, 'liked' => false, 'likes_count' => 0)
    end

    it '좋아요하지 않은 포스트를 취소해도 200과 liked: false를 반환한다' do
      post_record = Post.create!(body: '<p>좋아요 없는 글</p>', user: users(:john))
      delete("/api/v1/posts/#{post_record.slug}/like", headers:)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('likeable_slug' => post_record.slug, 'liked' => false, 'likes_count' => 0)
    end
  end
end
