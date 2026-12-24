# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../../support/api_snapshots'

RSpec.describe 'Registrations', type: :request do
  include ApiSnapshots
  fixtures :users, :fedipub_actors

  validation_schema = {
    type: :object,
    properties: {
      error: { type: :string },
      messages: { type: :array, items: { type: :string } },
      fields: {
        type: :object,
        additionalProperties: { type: :array, items: { type: :string } },
        description: '모델 속성 이름(username, email, name, password, password_confirmation)별 오류 메시지'
      }
    },
    required: %w[error messages fields]
  }
  rate_limited_schema = { '$ref' => '#/components/schemas/rate_limited' }

  path '/api/v1/auth/signup' do
    post '회원가입' do
      tags 'Authentication'
      description <<~DESC
        이메일·사용자명·비밀번호로 가입합니다. 이메일 확인이 필요한 계정은 세션 로그인 없이 안내 문구만 flash로 남기고,
        확인이 끝난 계정(`active_for_authentication?`)은 세션 쿠키로 로그인됩니다. 가입 호스트와 로케일은 서버가 정합니다.
        CF-Connecting-IP 기준 1시간 10회, remote_ip 기준 15분 300회로 제한합니다.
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
                        username: { type: :string }, email: { type: :string, format: 'email' }, name: { type: :string },
                        password: { type: :string, format: 'password' }, password_confirmation: { type: :string, format: 'password' }
                      },
                      required: %w[username email password password_confirmation]
                    }
                  },
                  required: %w[user]
                }

      response '201', '가입 성공' do
        let(:body) do
          { user: { username: 'newbie', email: 'newbie@example.com', name: '뉴비', password: 'password123', password_confirmation: 'password123' } }
        end

        schema type: :object, properties: { redirect_to: { type: :string } }, required: %w[redirect_to]

        run_test! do |created|
          user = User.find_by!(email: 'newbie@example.com')
          expect(created.parsed_body).to eq('redirect_to' => '/')
          expect(created.headers['Cache-Control']).to eq('no-store')
          expect(user.signup_host).to eq(User::SUPPORTED_SIGNUP_HOSTS.first)
          expect(user.locale).to be_present
          expect(flash[:notice]).to eq('가입이 완료되었습니다. 이메일로 발송된 확인 링크를 클릭해 계정을 활성화해 주세요.')
          expect(request.session_options[:renew]).to be(true)
          get api_v1_account_path, as: :json
          expect(response).to have_http_status(:unauthorized)
          get root_path
          expect(response.body).to include('가입이 완료되었습니다. 이메일로 발송된 확인 링크를 클릭해 계정을 활성화해 주세요.')
          expect_api_snapshot(created, 'post_api_v1_auth_signup_created')
        end
      end

      response '422', '검증 실패' do
        let(:body) do
          { user: { username: 'john', email: 'dup@example.com', name: '중복', password: 'password123', password_confirmation: 'different' } }
        end

        schema validation_schema

        run_test! do |response|
          json = response.parsed_body
          expect(json['error']).to eq('validation_failed')
          expect(json['fields']['username']).not_to be_empty
          expect(json['fields']['password_confirmation']).not_to be_empty
          expect(json['messages']).to include(*json['fields'].flat_map { |attr, msgs| msgs.map { |m| User.human_attribute_name(attr) + ' ' + m } })
          expect(User.find_by(email: 'dup@example.com')).to be_nil
          expect_api_snapshot(response, 'post_api_v1_auth_signup_invalid')
        end
      end

      response '429', '가입 시도 횟수 초과' do
        let(:body) { { user: { username: 'x', email: 'x@example.com', name: 'x', password: 'password123', password_confirmation: 'password123' } } }

        schema rate_limited_schema
        before { allow(Rails.cache).to receive(:increment).and_return(11) }

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'rate_limited', 'message' => I18n.t('auth.rate_limited'))
          expect_api_snapshot(response, 'post_api_v1_auth_signup_rate_limited')
        end
      end
    end
  end

  describe 'POST /api/v1/auth/signup 횟수 제한과 로그인' do
    let(:store) { ActiveSupport::Cache::MemoryStore.new }

    before { allow(Rails.cache).to receive(:increment) { |key, *args, **opts| store.increment(key, *args, **opts) } }

    def signup(index, ip: '203.0.113.7')
      post api_v1_auth_signup_path,
           params: { user: { username: "newbie#{index}", email: "newbie#{index}@example.com", name: '뉴비', password: 'password123', password_confirmation: 'password123' } },
           headers: { 'CF-Connecting-IP' => ip }, as: :json
    end

    it '같은 CF IP의 11번째 요청은 429다' do
      10.times do |i|
        signup(i)
        expect(response).to have_http_status(:created)
      end

      signup(10)
      expect(response).to have_http_status(:too_many_requests)
      expect(response.parsed_body['message']).to eq(I18n.t('auth.rate_limited'))
      expect(User.find_by(email: 'newbie10@example.com')).to be_nil
    end

    it '확인이 필요 없는 계정은 가입 직후 세션으로 로그인된다' do
      allow_any_instance_of(User).to receive(:active_for_authentication?).and_return(true)
      signup(1)

      expect(response).to have_http_status(:created)
      expect(flash[:notice]).to eq(I18n.t('devise.registrations.signed_up'))
      get api_v1_account_path, as: :json
      expect(response).to have_http_status(:ok)
    end
  end
end
