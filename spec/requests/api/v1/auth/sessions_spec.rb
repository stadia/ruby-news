# frozen_string_literal: true

require 'swagger_helper'

RSpec.describe 'Sessions', type: :request do
  fixtures :users, :fedipub_actors

  path '/api/v1/auth/login' do
    post '로그인' do
      tags 'Authentication'
      description <<~DESC
        이메일과 비밀번호로 로그인하여 JWT 액세스 토큰과 리프레시 토큰을 발급받습니다.

        응답 헤더 `Authorization`에 Bearer 토큰이 포함됩니다.

        `session_only: true`를 보내면 웹 SPA용 세션 쿠키 로그인으로 동작해 토큰(`Authorization` 헤더, `refresh_token`)을 발급하지 않고,
        응답에 로그인 뒤 이동할 `redirect_to`를 담습니다.
      DESC
      consumes 'application/json'
      produces 'application/json'
      security []
      parameter name: :body,
                in: :body,
                required: true,
                schema: {
                  type: :object,
                  properties: {
                    user: {
                      type: :object,
                      properties: {
                        email: { type: :string, format: 'email', description: '이메일 주소' },
                        password: { type: :string, format: 'password', description: '비밀번호' }
                      },
                      required: %w[email password]
                    },
                    session_only: { type: :boolean, description: 'true면 토큰 없이 세션 쿠키로만 로그인한다(웹 SPA)' }
                  },
                  required: %w[user]
                }

      response '200', '로그인 성공' do
        header 'Authorization', schema: { type: :string, pattern: '^Bearer .+$' },
                                required: true,
                                description: 'Bearer 접두사를 포함한 JWT 액세스 토큰'

        let(:body) { { user: { email: 'john@example.com', password: 'password' } } }

        schema type: :object,
               properties: {
                 user: {
                   type: :object,
                   properties: {
                     id: { type: :integer },
                     email: { type: :string },
                     name: { type: :string, nullable: true },
                     username: { type: :string },
                     unconfirmed_email: { type: :string, nullable: true },
                     confirmed_at: { type: :string, format: 'date-time', nullable: true },
                     likees_count: { type: :integer },
                     created_at: { type: :string, format: 'date-time' },
                     updated_at: { type: :string, format: 'date-time' },
                     avatar_url: { type: :string, nullable: true }
                   },
                   required: %w[id email username likees_count created_at updated_at]
                 },
                 refresh_token: { type: :string, description: '리프레시 토큰' }
               },
               required: %w[user refresh_token]

        run_test! do |response|
          expect(response.headers["Authorization"]).to match(/\ABearer \S+\z/)
          expect(response.headers["Cache-Control"]).to eq("no-store")
        end
      end

      response '200', '세션 전용 로그인 성공(토큰 없음)' do
        let(:body) { { user: { email: 'john@example.com', password: 'password' }, session_only: true } }

        schema type: :object,
               properties: {
                 user: { type: :object, properties: { id: { type: :integer }, email: { type: :string }, username: { type: :string } },
                         required: %w[id email username] },
                 redirect_to: { type: :string, description: '로그인 뒤 이동할 경로. 저장된 위치가 없으면 /' }
               },
               required: %w[user redirect_to]

        run_test! do |response|
          expect(response.headers['Authorization']).to be_nil
          expect(response.headers['Cache-Control']).to eq('no-store')
          expect(response.parsed_body.keys.sort).to eq(%w[redirect_to user])
          expect(response.parsed_body['redirect_to']).to eq('/')
          expect(RefreshToken.count).to eq(@refresh_tokens_before)
          get api_v1_account_path
          expect(response).to have_http_status(:ok)
        end

        before { @refresh_tokens_before = RefreshToken.count }
      end

      response '401', '로그인 실패' do
        let(:body) { { user: { email: 'bad@example.com', password: 'wrong' } } }

        schema type: :object,
               properties: {
                 error: { type: :string },
                 reason: { type: :string, description: '실패 사유(invalid, unconfirmed, unauthenticated 등). 없는 이메일도 invalid로 내려 계정 존재 여부를 숨긴다' }
               },
               required: %w[error reason]

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'unauthorized', 'reason' => 'invalid')
        end
      end

      response '429', '로그인 시도 횟수 초과' do
        let(:body) { { user: { email: 'john@example.com', password: 'wrong' } } }

        schema type: :object,
               properties: { error: { type: :string }, message: { type: :string } },
               required: %w[error message]

        before do
          allow(Rails.cache).to receive(:increment).and_return(11)
        end

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'rate_limited', 'message' => I18n.t('sessions.rate_limited'))
        end
      end
    end
  end

  path '/api/v1/auth/logout' do
    delete '로그아웃' do
      tags 'Authentication'
      description '유효한 Bearer 토큰을 보내면 인증된 사용자를 로그아웃하고 활성 리프레시 토큰을 모두 폐기합니다. 세션 쿠키로 호출하면 세션만 끝내고 리프레시 토큰은 남깁니다. 미인증 상태에서도 204를 반환합니다.'
      produces 'application/json'
      security [ { bearer_auth: [] }, {} ]

      response '204', '로그아웃 성공 (미인증 상태 포함)' do
        context 'Bearer 토큰이 있는 경우' do
          let(:Authorization) do
            post api_v1_auth_login_path, params: { user: { email: users(:john).email, password: 'password' } }, as: :json
            token = response.headers.fetch('Authorization')
            reset!
            token
          end

          run_test! do
            expect(users(:john).refresh_tokens.active).to be_empty
          end
        end

        context 'Bearer 토큰이 없는 경우' do
          run_test!
        end

        context '세션 쿠키로 로그아웃하는 경우' do
          before do
            RefreshToken.issue(users(:john))
            post api_v1_auth_login_path, params: { user: { email: users(:john).email, password: 'password' }, session_only: true }, as: :json
          end

          run_test! do
            expect(users(:john).refresh_tokens.active.count).to eq(1)
            get api_v1_account_path, headers: { 'Accept' => 'application/json' }
            expect(response).to have_http_status(:unauthorized)
          end
        end
      end
    end
  end

  describe 'POST /api/v1/auth/login 횟수 제한' do
    let(:store) { ActiveSupport::Cache::MemoryStore.new }

    before do
      allow(Rails.cache).to receive(:increment) { |key, *args, **opts| store.increment(key, *args, **opts) }
    end

    def login(email, ip: nil)
      headers = ip ? { 'CF-Connecting-IP' => ip } : {}
      post api_v1_auth_login_path, params: { user: { email:, password: 'wrong' } }, headers:, as: :json
    end

    it '같은 이메일의 11번째 요청은 429다' do
      10.times do
        login('john@example.com')
        expect(response).to have_http_status(:unauthorized)
      end

      login('john@example.com')
      expect(response).to have_http_status(:too_many_requests)
      expect(response.parsed_body).to eq('error' => 'rate_limited', 'message' => I18n.t('sessions.rate_limited'))
    end

    it '이메일 대소문자와 앞뒤 공백은 같은 카운터로 센다' do
      10.times { |i| login(i.even? ? 'john@example.com' : '  John@Example.com ') }

      login('JOHN@example.com')
      expect(response).to have_http_status(:too_many_requests)
    end

    it '같은 CF-Connecting-IP는 이메일을 바꿔도 51번째 요청이 429다' do
      50.times do |i|
        login("user#{i}@example.com", ip: '203.0.113.7')
        expect(response).to have_http_status(:unauthorized)
      end

      login('another@example.com', ip: '203.0.113.7')
      expect(response).to have_http_status(:too_many_requests)
    end

    it 'CF-Connecting-IP가 다르면 IP 한도를 따로 센다' do
      50.times { |i| login("user#{i}@example.com", ip: '203.0.113.7') }

      login('another@example.com', ip: '203.0.113.8')
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'POST /api/v1/auth/login 인증 실패 사유' do
    it '없는 이메일도 invalid다' do
      post api_v1_auth_login_path, params: { user: { email: 'nobody@example.com', password: 'x' } }, as: :json

      expect(response.parsed_body).to eq('error' => 'unauthorized', 'reason' => 'invalid')
    end

    it '이메일 확인 전 사용자는 unconfirmed다' do
      user = users(:john)
      user.update_columns(confirmed_at: nil)

      post api_v1_auth_login_path, params: { user: { email: user.email, password: 'password' } }, as: :json

      expect(response).to have_http_status(:unauthorized)
      expect(response.parsed_body).to eq('error' => 'unauthorized', 'reason' => 'unconfirmed')
    end
  end

  describe 'POST /api/v1/auth/login 모바일 계약' do
    it 'session_only가 없으면 refresh_token과 Authorization을 모두 준다' do
      post api_v1_auth_login_path, params: { user: { email: users(:john).email, password: 'password' } }, as: :json

      expect(response.parsed_body.keys.sort).to eq(%w[refresh_token user])
      expect(response.headers['Authorization']).to match(/\ABearer \S+\z/)
    end
  end
end
