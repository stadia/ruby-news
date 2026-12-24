# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../../support/api_snapshots'

RSpec.describe 'Passwords', type: :request do
  include ApiSnapshots
  fixtures :users, :fedipub_actors

  validation_schema = {
    type: :object,
    properties: {
      error: { type: :string },
      messages: { type: :array, items: { type: :string } },
      fields: { type: :object, additionalProperties: { type: :array, items: { type: :string } } }
    },
    required: %w[error messages fields]
  }
  redirect_schema = { type: :object, properties: { redirect_to: { type: :string } }, required: %w[redirect_to] }
  rate_limited_schema = { '$ref' => '#/components/schemas/rate_limited' }

  path '/api/v1/auth/password' do
    post '비밀번호 재설정 메일 요청' do
      tags 'Authentication'
      description <<~DESC
        이메일로 비밀번호 재설정 메일을 보냅니다. 이메일이 등록돼 있는지와 관계없이 같은 200과 같은 안내 문구를 돌려줍니다(paranoid).
        이메일(공백 제거·소문자) 기준 1시간 5회, CF-Connecting-IP 기준 1시간 20회, remote_ip 기준 15분 300회로 제한합니다.
      DESC
      consumes 'application/json'
      produces 'application/json'
      security []
      parameter name: :body, in: :body, required: true,
                schema: {
                  type: :object,
                  properties: { user: { type: :object, properties: { email: { type: :string, format: 'email' } }, required: %w[email] } },
                  required: %w[user]
                }

      response '200', '요청 접수' do
        schema redirect_schema

        context '등록된 이메일' do
          let(:body) { { user: { email: users(:john).email } } }

          run_test! do |response|
            expect(response.parsed_body).to eq('redirect_to' => '/login')
            expect(flash[:notice]).to eq(I18n.t('devise.passwords.send_paranoid_instructions'))
            expect(ActionMailer::Base.deliveries.size).to eq(1)
            expect_api_snapshot(response, 'post_api_v1_auth_password_success')
          end
        end

        context '등록되지 않은 이메일' do
          let(:body) { { user: { email: 'nobody@example.com' } } }

          run_test! do |response|
            expect(response.parsed_body).to eq('redirect_to' => '/login')
            expect(flash[:notice]).to eq(I18n.t('devise.passwords.send_paranoid_instructions'))
            expect(ActionMailer::Base.deliveries).to be_empty
            expect_api_snapshot(response, 'post_api_v1_auth_password_unknown_email')
          end
        end
      end

      response '429', '요청 횟수 초과' do
        let(:body) { { user: { email: users(:john).email } } }

        schema rate_limited_schema
        before { allow(Rails.cache).to receive(:increment).and_return(100) }

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'rate_limited', 'message' => I18n.t('auth.rate_limited'))
        end
      end
    end

    put '새 비밀번호 설정' do
      tags 'Authentication'
      description <<~DESC
        메일로 받은 재설정 토큰과 새 비밀번호를 보냅니다. 성공하면 활성 계정은 세션 쿠키로 로그인되고, 미확인 계정은 로그인 없이 안내만 남깁니다.
        CF-Connecting-IP 기준 1시간 20회, remote_ip 기준 15분 300회로 제한합니다.
      DESC
      consumes 'application/json'
      produces 'application/json'
      security []
      parameter name: :body, in: :body, required: true,
                schema: {
                  type: :object,
                  properties: {
                    user: {
                      type: :object,
                      properties: {
                        reset_password_token: { type: :string }, password: { type: :string, format: 'password' },
                        password_confirmation: { type: :string, format: 'password' }
                      },
                      required: %w[reset_password_token password password_confirmation]
                    }
                  },
                  required: %w[user]
                }

      let(:raw_token) { users(:john).send_reset_password_instructions }

      response '200', '비밀번호 변경' do
        let(:body) { { user: { reset_password_token: raw_token, password: 'newpassword1', password_confirmation: 'newpassword1' } } }

        schema redirect_schema

        context '활성 계정' do
          let(:raw_token) { 'snapshot-reset-token' }
          before do
            load_api_state('put_api_v1_auth_password_success')
            # 상태 SQL의 digest와 발급 시각은 비교용 서버의 키와 시각에 맞춰져 있다.
            users(:john).update_columns(reset_password_token: Devise.token_generator.digest(User, :reset_password_token, raw_token),
                                        reset_password_sent_at: Time.current)
          end

          run_test! do |created|
            expect(created.parsed_body).to eq('redirect_to' => '/')
            expect(flash[:notice]).to eq(I18n.t('devise.passwords.updated'))
            expect(users(:john).reload.valid_password?('newpassword1')).to be(true)
            get api_v1_account_path, as: :json
            expect(response).to have_http_status(:ok)
            expect_api_snapshot(created, 'put_api_v1_auth_password_success')
          end
        end

        context '미확인 계정' do
          let(:raw_token) do
            token = users(:john).send_reset_password_instructions
            users(:john).update_columns(confirmed_at: nil)
            token
          end

          run_test! do |created|
            expect(created.parsed_body).to eq('redirect_to' => '/')
            expect(flash[:notice]).to eq(I18n.t('devise.passwords.updated_not_active'))
            expect(users(:john).reload.valid_password?('newpassword1')).to be(true)
            get api_v1_account_path, as: :json
            expect(response).to have_http_status(:unauthorized)
          end
        end
      end

      response '422', '검증 실패' do
        schema validation_schema

        context '잘못된 토큰' do
          let(:body) { { user: { reset_password_token: 'bogus', password: 'newpassword1', password_confirmation: 'newpassword1' } } }

          run_test! do |response|
            expect(response.parsed_body['error']).to eq('validation_failed')
            expect(response.parsed_body['fields']['reset_password_token']).not_to be_empty
            expect(users(:john).reload.valid_password?('password')).to be(true)
            expect_api_snapshot(response, 'put_api_v1_auth_password_invalid_token')
          end
        end

        context '짧은 비밀번호' do
          let(:body) { { user: { reset_password_token: raw_token, password: 'short', password_confirmation: 'short' } } }

          run_test! do |response|
            expect(response.parsed_body['fields']['password']).not_to be_empty
            expect(users(:john).reload.valid_password?('password')).to be(true)
          end
        end
      end

      response '429', '요청 횟수 초과' do
        let(:body) { { user: { reset_password_token: 'x', password: 'newpassword1', password_confirmation: 'newpassword1' } } }

        schema rate_limited_schema
        before { allow(Rails.cache).to receive(:increment).and_return(100) }

        run_test!
      end
    end
  end

  describe 'POST /api/v1/auth/password 횟수 제한' do
    let(:store) { ActiveSupport::Cache::MemoryStore.new }

    before { allow(Rails.cache).to receive(:increment) { |key, *args, **opts| store.increment(key, *args, **opts) } }

    it '같은 이메일(대소문자·공백 무시)의 6번째 요청은 429다' do
      5.times do |i|
        post api_v1_auth_password_path, params: { user: { email: i.even? ? 'john@example.com' : ' John@Example.com ' } }, as: :json
        expect(response).to have_http_status(:ok)
      end

      post api_v1_auth_password_path, params: { user: { email: 'JOHN@example.com' } }, as: :json
      expect(response).to have_http_status(:too_many_requests)
    end

    it 'user 파라미터가 해시가 아니어도 500 대신 200이다' do
      post api_v1_auth_password_path, params: { user: 'x' }, as: :json
      expect(response).to have_http_status(:ok)
    end
  end
end
