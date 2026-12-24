# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../../support/api_snapshots'

RSpec.describe 'Confirmations', type: :request do
  include ApiSnapshots
  fixtures :users, :fedipub_actors

  path '/api/v1/auth/confirmation' do
    post '확인 메일 재전송' do
      tags 'Authentication'
      description <<~DESC
        이메일 확인 메일을 다시 보냅니다. 이메일이 등록돼 있는지, 이미 확인했는지와 관계없이 같은 200과 같은 안내 문구를 돌려줍니다(paranoid).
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
        schema type: :object, properties: { redirect_to: { type: :string } }, required: %w[redirect_to]

        context '확인 전 사용자' do
          before { load_api_state('post_api_v1_auth_confirmation_success') }

          let(:body) { { user: { email: users(:john).email } } }

          run_test! do |response|
            expect(response.parsed_body).to eq('redirect_to' => '/')
            expect(flash[:notice]).to eq(I18n.t('devise.confirmations.send_paranoid_instructions'))
            expect(ActionMailer::Base.deliveries.size).to eq(1)
            expect_api_snapshot(response, 'post_api_v1_auth_confirmation_success')
          end
        end

        context '없는 이메일' do
          let(:body) { { user: { email: 'nobody@example.com' } } }

          run_test! do |response|
            expect(response.parsed_body).to eq('redirect_to' => '/')
            expect(flash[:notice]).to eq(I18n.t('devise.confirmations.send_paranoid_instructions'))
            expect(ActionMailer::Base.deliveries).to be_empty
            expect_api_snapshot(response, 'post_api_v1_auth_confirmation_unknown_email')
          end
        end
      end

      response '429', '요청 횟수 초과' do
        let(:body) { { user: { email: 'john@example.com' } } }

        schema '$ref' => '#/components/schemas/rate_limited'
        before { allow(Rails.cache).to receive(:increment).and_return(100) }

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'rate_limited', 'message' => I18n.t('auth.rate_limited'))
        end
      end
    end
  end

  describe 'POST /api/v1/auth/confirmation 횟수 제한' do
    let(:store) { ActiveSupport::Cache::MemoryStore.new }

    before { allow(Rails.cache).to receive(:increment) { |key, *args, **opts| store.increment(key, *args, **opts) } }

    it '같은 이메일의 6번째 요청은 429다' do
      5.times do
        post api_v1_auth_confirmation_path, params: { user: { email: 'john@example.com' } }, as: :json
        expect(response).to have_http_status(:ok)
      end

      post api_v1_auth_confirmation_path, params: { user: { email: 'john@example.com' } }, as: :json
      expect(response).to have_http_status(:too_many_requests)
    end
  end
end
