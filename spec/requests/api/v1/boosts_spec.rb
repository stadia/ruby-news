# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../support/api_snapshots'

RSpec.describe 'Boosts', type: :request do
  include ApiSnapshots

  fixtures :users, :articles, :sites, :fedipub_actors

  # Helper to get a valid JWT
  def auth_token(user)
    post api_v1_auth_login_path, params: { user: { email: user.email, password: 'password' } }, as: :json
    response.headers['Authorization']
  end

  path '/api/v1/articles/{article_id}/boost' do
    post '기사 부스트' do
      tags 'Boosts'
      description '지정된 기사를 부스트(공유)합니다. 인증이 필요합니다.'
      consumes 'application/json'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :article_id,
                in: :path,
                type: :string,
                required: true,
                description: '기사 slug'

      response '201', '부스트 생성 성공' do
        schema type: :object,
               properties: {
                 boostable_type: { type: :string },
                 boostable_slug: { type: :string },
                 boosted: { type: :boolean },
                 boosts_count: { type: :integer }
               },
               required: %w[boostable_type boostable_slug boosted boosts_count]

        before { load_api_state('post_api_v1_articles_slug_boost_created') }
        let(:article_id) { articles(:ruby_article).slug }
        let(:Authorization) { auth_token(users(:john)) }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_articles_slug_boost_created') }
      end

      response '401', '인증 실패' do
        schema type: :object,
               properties: {
                 error: { type: :string }
               },
               required: %w[error]

        let(:article_id) { articles(:ruby_article).slug }
        let(:Authorization) { nil }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_articles_slug_boost_unauthorized') }
      end
    end

    delete '기사 부스트 취소' do
      tags 'Boosts'
      description '지정된 기사의 부스트를 취소합니다. 인증이 필요합니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :article_id,
                in: :path,
                type: :string,
                required: true,
                description: '기사 slug'

      response '200', '부스트 취소 성공' do
        schema type: :object,
               properties: {
                 boostable_type: { type: :string },
                 boostable_slug: { type: :string },
                 boosted: { type: :boolean },
                 boosts_count: { type: :integer }
               },
               required: %w[boostable_type boostable_slug boosted boosts_count]

        before { load_api_state('delete_api_v1_articles_slug_boost_success') }
        let(:article_id) { articles(:ruby_article).slug }
        let(:Authorization) { auth_token(users(:john)) }

        run_test! { |response| expect_api_snapshot(response, 'delete_api_v1_articles_slug_boost_success') }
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

  path '/api/v1/posts/{post_id}/boost' do
    post '포스트 부스트' do
      tags 'Boosts'
      description '지정된 포스트를 부스트(공유)합니다. 인증이 필요합니다.'
      consumes 'application/json'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :post_id,
                in: :path,
                type: :string,
                required: true,
                description: '포스트 slug'

      response '201', '부스트 생성 성공' do
        schema type: :object,
               properties: {
                 boostable_type: { type: :string },
                 boostable_slug: { type: :string },
                 boosted: { type: :boolean },
                 boosts_count: { type: :integer }
               },
               required: %w[boostable_type boostable_slug boosted boosts_count]

        before { load_api_state('post_api_v1_posts_slug_boost_created') }
        let(:post_id) { 'thread-root' }
        let(:Authorization) { auth_token(users(:john)) }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_posts_slug_boost_created') }
      end

      response '401', '인증 실패' do
        schema type: :object,
               properties: {
                 error: { type: :string }
               },
               required: %w[error]

        let(:post_id) { 'nonexistent-slug' }
        let(:Authorization) { nil }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_posts_slug_boost_unauthorized') }
      end
    end

    delete '포스트 부스트 취소' do
      tags 'Boosts'
      description '지정된 포스트의 부스트를 취소합니다. 인증이 필요합니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :post_id,
                in: :path,
                type: :string,
                required: true,
                description: '포스트 slug'

      response '200', '부스트 취소 성공' do
        schema type: :object,
               properties: {
                 boostable_type: { type: :string },
                 boostable_slug: { type: :string },
                 boosted: { type: :boolean },
                 boosts_count: { type: :integer }
               },
               required: %w[boostable_type boostable_slug boosted boosts_count]

        before { load_api_state('delete_api_v1_posts_slug_boost_success') }
        let(:post_id) { 'thread-root' }
        let(:Authorization) { auth_token(users(:john)) }

        run_test! { |response| expect_api_snapshot(response, 'delete_api_v1_posts_slug_boost_success') }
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

  describe '이미 부스트가 없는 대상의 취소(멱등)' do
    let(:headers) { { 'Accept' => 'application/json', 'Authorization' => auth_token(users(:john)) } }

    it '부스트하지 않은 기사를 취소해도 200과 boosted: false를 반환한다' do
      article = articles(:ruby_article)
      delete("/api/v1/articles/#{article.slug}/boost", headers:)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('boostable_slug' => article.slug, 'boosted' => false, 'boosts_count' => 0)
    end

    it '부스트하지 않은 포스트를 취소해도 200과 boosted: false를 반환한다' do
      post_record = Post.create!(body: '<p>부스트 없는 글</p>', user: users(:john))
      delete("/api/v1/posts/#{post_record.slug}/boost", headers:)

      expect(response).to have_http_status(:ok)
      expect(response.parsed_body).to include('boostable_slug' => post_record.slug, 'boosted' => false, 'boosts_count' => 0)
    end
  end
end
