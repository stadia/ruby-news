# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../support/api_snapshots'

RSpec.describe 'BlogDrafts', type: :request do
  include ApiSnapshots

  fixtures :users

  def auth_token(user)
    post api_v1_auth_login_path, params: { user: { email: user.email, password: 'password' } }, as: :json
    response.headers['Authorization']
  end

  path '/api/v1/blog_drafts' do
    post '블로그 편집기로 넘길 작성창 본문 보관' do
      tags 'BlogDrafts'
      description <<~DESC
        작성창 본문을 캐시에 1주일 보관하고 키를 돌려줍니다. 클라이언트는 이 키로 `/blog_posts/new?draft_key=`를 열어 편집기에 본문을 이어 받습니다.
        보관한 사용자만 읽을 수 있으며 TTL(1주일) 동안 유지됩니다. body가 없으면 빈 본문을 보관합니다.
      DESC
      consumes 'application/json'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :payload, in: :body, required: true, schema: {
        type: :object,
        properties: { body: { type: :string, description: 'HTML 본문' } }
      }

      let(:Authorization) { auth_token(users(:john)) }
      let(:payload) { { body: '<p>넘길 본문</p>' } }

      response '201', '보관 성공' do
        schema type: :object, properties: { draft_key: { type: :string } }, required: %w[draft_key]

        around do |example|
          original = Rails.cache
          Rails.cache = ActiveSupport::Cache::MemoryStore.new
          example.run
        ensure
          Rails.cache = original
        end

        run_test! do |response|
          key = JSON.parse(response.body)['draft_key']
          expect(key).to match(/\A\h{16}\z/)
          expect(Rails.cache.read("blog_draft:#{users(:john).id}:#{key}")).to eq('<p>넘길 본문</p>')
          expect_api_snapshot(response, 'post_api_v1_blog_drafts_created', redact: [ %w[draft_key] ])
        end

        context 'body가 없음' do
          let(:payload) { {} }

          run_test! do |response|
            key = JSON.parse(response.body)['draft_key']
            expect(Rails.cache.read("blog_draft:#{users(:john).id}:#{key}")).to eq('')
          end
        end
      end

      response '503', '보관 실패(캐시 쓰기 실패)' do
        schema type: :object, properties: { error: { type: :string }, message: { type: :string } }, required: %w[error message]

        before { allow(Rails.cache).to receive(:write).and_return(false) }

        run_test! do |response|
          body = JSON.parse(response.body)
          expect(body['error']).to eq('draft_stash_failed')
          expect(body['message']).to eq(I18n.t('posts.blog.draft_stash_failed'))
          expect_api_snapshot(response, 'post_api_v1_blog_drafts_stash_failed')
        end
      end

      response '401', '인증 실패' do
        let(:Authorization) { nil }

        run_test! { |response| expect_api_snapshot(response, 'post_api_v1_blog_drafts_unauthorized') }
      end
    end
  end

  path '/api/v1/blog_drafts/{key}' do
    get '보관한 작성창 본문 꺼내기' do
      tags 'BlogDrafts'
      description '`POST /api/v1/blog_drafts`로 보관한 본문을 읽습니다. TTL 동안 재조회할 수 있고, 없거나 만료됐거나 남의 키면 404입니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :key, in: :path, type: :string, required: true, description: '보관 키'

      let(:Authorization) { auth_token(users(:john)) }
      let(:owner) { users(:john) }
      let(:key) { BlogDrafts.stash(user: owner, body: '<p>보관한 본문</p>') }

      around do |example|
        original = Rails.cache
        Rails.cache = ActiveSupport::Cache::MemoryStore.new
        example.run
      ensure
        Rails.cache = original
      end

      response '200', '꺼내기 성공' do
        schema type: :object, properties: { body: { type: :string } }, required: %w[body]

        run_test! do |response|
          expect(JSON.parse(response.body)).to eq('body' => '<p>보관한 본문</p>')
          expect_api_snapshot(response, 'get_api_v1_blog_drafts_key_success')
        end
      end

      it '같은 키를 두 번째로 조회해도 보관한 본문을 그대로 돌려준다' do
        2.times { get "/api/v1/blog_drafts/#{key}", headers: { 'Authorization' => send(:Authorization) } }

        expect(response).to have_http_status(:ok)
        expect(JSON.parse(response.body)).to eq('body' => '<p>보관한 본문</p>')
      end

      response '404', '없거나 남의 키' do
        schema type: :object, properties: { error: { type: :string } }, required: %w[error]

        context '없는 키' do
          let(:key) { 'abcdef0123456789' }

          run_test! do |response|
            expect(JSON.parse(response.body)).to eq('error' => 'not_found')
            expect_api_snapshot(response, 'get_api_v1_blog_drafts_key_not_found')
          end
        end

        context '남의 키' do
          let(:owner) { users(:jane) }

          run_test! do |response|
            expect(JSON.parse(response.body)).to eq('error' => 'not_found')
            expect(BlogDrafts.read(user: owner, key:)).to eq('<p>보관한 본문</p>')
          end
        end
      end

      response '401', '인증 실패' do
        let(:Authorization) { nil }
        let(:key) { 'abcdef0123456789' }

        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_blog_drafts_key_unauthorized') }
      end
    end
  end
end
