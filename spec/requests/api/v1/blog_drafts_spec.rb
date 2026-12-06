# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'BlogDrafts', type: :request do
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
        본문은 한 번 꺼내면 지워지고 보관한 사용자만 꺼낼 수 있습니다. body가 없으면 빈 본문을 보관합니다.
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
        end

        context 'body가 없음' do
          let(:payload) { {} }

          run_test! do |response|
            key = JSON.parse(response.body)['draft_key']
            expect(Rails.cache.read("blog_draft:#{users(:john).id}:#{key}")).to eq('')
          end
        end

        context '받은 키로 블로그 편집기를 열면' do
          run_test! do |created|
            key = JSON.parse(created.body)['draft_key']
            get '/blog_posts/new', params: { draft_key: key }, headers: { 'Authorization' => send(:Authorization) }
            expect(response.body).to include('넘길 본문')
            expect(Rails.cache.read("blog_draft:#{users(:john).id}:#{key}")).to be_nil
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
        end
      end

      response '401', '인증 실패' do
        let(:Authorization) { nil }

        run_test!
      end
    end
  end
end
