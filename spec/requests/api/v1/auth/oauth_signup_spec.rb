# frozen_string_literal: true

require 'swagger_helper'
require_relative '../../../../support/api_snapshots'

RSpec.describe 'OAuth 가입 마무리', type: :request do
  include ApiSnapshots
  fixtures :users, :fedipub_actors

  let(:email_verified) { true }
  missing_schema = { type: :object, properties: { error: { type: :string }, message: { type: :string } }, required: %w[error message] }

  # 실제 OmniAuth 콜백으로 세션에 oauth_signup payload를 만든다.
  def start_oauth_signup
    OmniAuth.config.test_mode = true
    OmniAuth.config.mock_auth[:google_oauth2] = OmniAuth::AuthHash.new(
      provider: 'google_oauth2', uid: 'google-new-spa-1',
      info: { email: 'oauth-spa-1@example.com', name: 'Oauth Spa', email_verified: email_verified }
    )
    allow(Configs::GoogleOauth).to receive(:configured?).and_return(true)
    get user_google_oauth2_omniauth_callback_path
    expect(session[:oauth_signup]).to be_present
  end

  after do
    OmniAuth.config.test_mode = false
    OmniAuth.config.mock_auth[:google_oauth2] = nil
  end

  path '/api/v1/auth/oauth_signup' do
    get 'OAuth 가입 마무리 입력값 조회' do
      tags 'Authentication'
      description <<~DESC
        OAuth 콜백이 세션에 남긴 가입 정보와 제안 username을 돌려줍니다. 세션 쿠키 전용이며 payload가 없으면 404입니다.
      DESC
      produces 'application/json'
      security []

      response '200', '가입 정보' do
        schema type: :object,
               properties: { provider: { type: :string }, name: { type: :string, nullable: true }, email: { type: :string, nullable: true }, username: { type: :string } },
               required: %w[provider username]

        before { start_oauth_signup }

        run_test! do |response|
          expect(response.parsed_body).to eq(
            'provider' => 'google_oauth2', 'name' => 'Oauth Spa', 'email' => 'oauth-spa-1@example.com',
            'username' => OauthAccounts::Callbacks.suggest_username(name: 'Oauth Spa', email: 'oauth-spa-1@example.com')
          )
          expect_api_snapshot(response, 'get_api_v1_auth_oauth_signup_success')
        end
      end

      response '404', '가입 세션 없음' do
        schema missing_schema

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'session_missing', 'message' => I18n.t('users.oauth_signup.session_missing'))
          expect_api_snapshot(response, 'get_api_v1_auth_oauth_signup_session_missing')
        end
      end
    end

    post 'OAuth 가입 완료' do
      tags 'Authentication'
      description <<~DESC
        세션의 OAuth 가입 정보와 입력한 username으로 계정을 만듭니다. 이메일이 확인된 계정은 세션 로그인 후 로그인 전에 보던 화면(없으면 `/`)으로,
        확인이 필요한 계정은 로그인 없이 `/login`으로 보냅니다. 안내 문구는 flash로 남고 성공하면 가입 세션을 비웁니다.
      DESC
      consumes 'application/json'
      produces 'application/json'
      security []
      parameter name: :body, in: :body, required: true,
                schema: { type: :object, properties: { user: { type: :object, properties: { username: { type: :string } }, required: %w[username] } }, required: %w[user] }

      let(:body) { { user: { username: 'oauthspa' } } }

      response '201', '가입 성공(활성 계정은 로그인, 미확인 계정은 로그인 안내)' do
        schema type: :object, properties: { redirect_to: { type: :string } }, required: %w[redirect_to]

        context '이메일 확인됨' do
          before { start_oauth_signup }

          run_test! do |created|
            expect(created.parsed_body).to eq('redirect_to' => '/')
            expect(flash[:notice]).to eq('Google 계정으로 로그인되었습니다.')
            expect(session[:oauth_signup]).to be_nil
            expect(User.find_by!(username: 'oauthspa').oauth_accounts.pluck(:uid)).to eq([ 'google-new-spa-1' ])
            get api_v1_account_path, as: :json
            expect(response).to have_http_status(:ok)
            expect_api_snapshot(created, 'post_api_v1_auth_oauth_signup_created')
          end
        end

        context '이메일 확인됨, 로그인 전에 보던 화면이 있음' do
          before do
            get new_user_session_path, params: { return_to: '/articles?q=ruby' }
            start_oauth_signup
          end

          run_test! do |created|
            expect(created.parsed_body).to eq('redirect_to' => '/articles?q=ruby')
            expect(session[:user_return_to]).to be_nil
          end
        end

        context '이메일 확인됨, 거부된 return_to' do
          before do
            get new_user_session_path, params: { return_to: '//evil.example/x' }
            start_oauth_signup
          end

          run_test! do |created|
            expect(created.parsed_body).to eq('redirect_to' => '/')
          end
        end

        context '이메일 확인 필요, 로그인 전에 보던 화면이 있음' do
          let(:email_verified) { false }

          before do
            get new_user_session_path, params: { return_to: '/feed' }
            start_oauth_signup
          end

          run_test! do |created|
            expect(created.parsed_body).to eq('redirect_to' => '/login')
            expect(session[:user_return_to]).to eq('/feed')
          end
        end

        context '이메일 확인 필요' do
          let(:email_verified) { false }

          before { start_oauth_signup }

          run_test! do |created|
            expect(created.parsed_body).to eq('redirect_to' => '/login')
            expect(flash[:notice]).to eq(I18n.t('devise.registrations.signed_up_but_unconfirmed'))
            expect(session[:oauth_signup]).to be_nil
            get api_v1_account_path, as: :json
            expect(response).to have_http_status(:unauthorized)
          end
        end
      end

      response '422', '가입 검증 실패' do
        let(:body) { { user: { username: users(:john).username } } }

        schema type: :object,
               properties: { error: { type: :string }, messages: { type: :array, items: { type: :string } },
                             fields: { type: :object, additionalProperties: { type: :array, items: { type: :string } } } },
               required: %w[error messages fields]

        before { start_oauth_signup }

        run_test! do |response|
          expect(response.parsed_body['error']).to eq('validation_failed')
          expect(response.parsed_body['fields']['username']).not_to be_empty
          expect(session[:oauth_signup]).to be_present
          expect_api_snapshot(response, 'post_api_v1_auth_oauth_signup_invalid')
        end
      end

      response '404', '가입 세션 없음' do
        schema missing_schema

        run_test! do |response|
          expect(response.parsed_body['error']).to eq('session_missing')
          expect_api_snapshot(response, 'post_api_v1_auth_oauth_signup_session_missing')
        end
      end
    end
  end
end
