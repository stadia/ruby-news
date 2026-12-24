# frozen_string_literal: true
# rbs_inline: enabled

require 'swagger_helper'
require_relative '../../../support/api_snapshots'

RSpec.describe 'Current User', type: :request do
  include ApiSnapshots
  fixtures :users, :fedipub_actors

  # Helper to get a valid JWT
  def auth_token(user)
    post api_v1_auth_login_path, params: { user: { email: user.email, password: 'password' } }, as: :json
    response.headers['Authorization']
  end

  path '/api/v1/account' do
    get '현재 사용자 정보 조회' do
      tags 'Account'
      description '현재 로그인된 사용자의 프로필 정보를 반환합니다. 인증이 필요합니다.'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]

      response '200', '사용자 정보 반환 성공' do
        schema type: :object,
               properties: {
                 user: {
                   type: :object,
                   properties: {
                     id: { type: :integer },
                     email: { type: :string, format: 'email' },
                     name: { type: :string, nullable: true },
                     username: { type: :string },
                     unconfirmed_email: { type: :string, nullable: true },
                     confirmed_at: { type: :string, format: 'date-time', nullable: true },
                     likees_count: { type: :integer },
                     created_at: { type: :string, format: 'date-time' },
                     updated_at: { type: :string, format: 'date-time' },
                     avatar_url: { type: :string, nullable: true },
                     locale: { type: :string, nullable: true }
                   },
                   required: %w[id email username likees_count created_at updated_at]
                 },
                 links: {
                   type: :object,
                   description: '헤더에 보여 줄 계정 링크(같은 출처 상대 경로). SPA는 이 경로를 하드코딩하지 않는다.',
                   properties: {
                     feed: { type: :string }, new_article: { type: :string },
                     profile: { type: :string }, settings: { type: :string }
                   },
                   required: %w[feed new_article profile settings]
                 }
               },
               required: %w[user links]

        let(:Authorization) { auth_token(users(:john)) }
        before { load_api_state('get_api_v1_account_success') }

        run_test! do |response|
          expect(response.headers["Cache-Control"]).to eq("no-store")
          links = response.parsed_body["links"]
          expect(links).not_to have_key("logout")
          expect(links["profile"]).to eq("/@#{users(:john).username}")
          expect(links.values_at("feed", "new_article", "settings")).to eq([ "/feed", "/articles/new", "/account/edit" ])
          expect(response.parsed_body["user"]).to have_key("locale")
          expect_api_snapshot(response, 'get_api_v1_account_success')
        end
      end

      response '401', '인증 실패' do
        schema type: :object,
               properties: {
                 error: { type: :string }
               },
               required: %w[error]

        let(:Authorization) { nil }

        run_test! { |response| expect_api_snapshot(response, 'get_api_v1_account_unauthorized') }
      end
    end
  end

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
  unauthorized_schema = { type: :object, properties: { error: { type: :string } }, required: %w[error] }
  rate_limited_schema = { '$ref' => '#/components/schemas/rate_limited' }

  png = Base64.decode64('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==')
  upload = ->(io, name, type) { Rack::Test::UploadedFile.new(io, type, original_filename: name) }
  png_upload = -> { upload.call(StringIO.new(png), 'avatar.png', 'image/png') }

  path '/api/v1/account' do
    patch '계정 정보 수정' do
      tags 'Account'
      description <<~DESC
        이름·이메일·언어·아바타를 고칩니다. 아바타 파일을 실어야 해서 multipart/form-data입니다.
        JSON이 아니므로 쿠키 세션으로 부르면 `X-CSRF-Token`이 필요합니다(Bearer 요청은 면제).
        이메일이 바뀌면 확인 메일이 가고 `unconfirmed_email`만 바뀝니다. 이메일을 바꿀 때는 쿠키·Bearer 요청 모두 `current_password`가 맞아야 합니다
        (탈취된 토큰만으로 이메일을 바꿔 계정을 넘겨받지 못하게 한다. 기존 Bearer 클라이언트는 이메일 변경 시 `current_password`를 함께 보내야 합니다).
        `current_password`가 없거나 틀리면 422(`fields.current_password`)로 거부되며 이름·아바타 등도 저장되지 않습니다.
        대소문자·앞뒤 공백만 다른 이메일은 변경으로 보지 않습니다. `remove_avatar`가 참이면 아바타를 지웁니다.
        사용자 기준 15분 20회로 제한합니다.
      DESC
      consumes 'multipart/form-data'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      # rswag 테스트는 formData를 {user: 값}으로 보내고, OpenAPI 3 명세는 실제 multipart 파트 이름(user[...])으로 선언한다.
      parameter name: :user, in: :formData, required: true,
                schema: {
                  type: :object,
                  properties: {
                    'user[name]': { type: :string },
                    'user[email]': { type: :string, format: 'email' },
                    'user[current_password]': { type: :string, description: '이메일을 바꿀 때만 필요' },
                    'user[locale]': { type: :string, description: 'ko, ja, en 또는 빈 값(자동)' },
                    'user[avatar]': { type: :string, format: :binary },
                    'user[remove_avatar]': { type: :string, description: '참(1)이면 아바타를 지운다' }
                  }
                }

      let(:Authorization) { auth_token(users(:john)) }
      let(:account_fields) { {} }
      # 폼은 항상 이메일을 함께 보낸다.
      let(:user) { { email: users(:john).email }.merge(account_fields) }

      response '200', '수정됨' do
        schema redirect_schema

        context '이름·locale' do
          let(:account_fields) { { name: '새이름', locale: 'ja', username: 'hijacked', roles: %w[admin] } }

          run_test! do |response|
            expect(response.parsed_body).to eq('redirect_to' => '/account/edit')
            expect(response.headers['Cache-Control']).to eq('no-store')
            expect(flash[:notice]).to eq('계정 정보가 성공적으로 업데이트되었습니다.')
            expect(users(:john).reload).to have_attributes(name: '새이름', locale: 'ja', username: 'john')
            expect(users(:john).admin?).to be false
            expect_api_snapshot(response, 'patch_api_v1_account_success')
          end
        end

        context '빈 locale은 자동(nil)으로 저장' do
          before { users(:john).update!(locale: 'ja') }
          let(:account_fields) { { locale: '' } }

          run_test! { expect(users(:john).reload.locale).to be_nil }
        end

        context '이메일 변경은 확인 대기' do
          let(:account_fields) { { email: 'changed@example.com', current_password: 'password' } }

          run_test! do
            user = users(:john).reload
            expect(user.unconfirmed_email).to eq('changed@example.com')
            expect(user.email).not_to eq('changed@example.com')
            expect(flash[:notice]).to eq(I18n.t('devise.registrations.update_needs_confirmation'))
          end
        end

        context '대소문자·앞뒤 공백만 다른 이메일은 현재 비밀번호 없이 저장' do
          let(:account_fields) { { email: "  #{users(:john).email.upcase}  ", name: '정규화유지' } }

          run_test! do
            user = users(:john).reload
            expect(user.name).to eq('정규화유지')
            expect(user.unconfirmed_email).to be_nil
          end
        end

        context '아바타 업로드' do
          let(:account_fields) { { avatar: png_upload.call } }

          run_test! { expect(users(:john).reload.avatar).to be_attached }
        end

        context '아바타 교체' do
          before { users(:john).avatar.attach(io: StringIO.new(png), filename: 'old.png', content_type: 'image/png') }
          let(:account_fields) { { avatar: upload.call(StringIO.new(png), 'new.png', 'image/png') } }

          run_test! do
            expect(users(:john).reload.avatar).to be_attached
            expect(users(:john).avatar.filename.to_s).to eq('new.png')
          end
        end

        context '아바타 삭제와 새 파일 동시 전송' do
          before { users(:john).avatar.attach(io: StringIO.new(png), filename: 'old.png', content_type: 'image/png') }
          let(:account_fields) { { remove_avatar: '1', avatar: upload.call(StringIO.new(png), 'new.png', 'image/png') } }

          run_test! do
            expect(users(:john).reload.avatar).to be_attached
            expect(users(:john).avatar.filename.to_s).to eq('new.png')
            expect(ActiveStorage::PurgeJob).to have_been_enqueued
          end
        end

        context '아바타 삭제' do
          before do
            users(:john).avatar.attach(io: StringIO.new(png), filename: 'a.png', content_type: 'image/png')
            expect(users(:john).fedipub_actor.reload.extensions).to have_key('icon')
          end
          let(:account_fields) { { remove_avatar: '1' } }

          run_test! do
            expect(users(:john).reload.avatar).not_to be_attached
            expect(users(:john).fedipub_actor.reload.extensions).not_to have_key('icon')
            expect(ActiveStorage::PurgeJob).to have_been_enqueued
          end
        end
      end

      response '422', '검증 실패' do
        schema validation_schema

        context '이미지가 아닌 파일' do
          let(:account_fields) { { name: '바뀌면안됨', avatar: upload.call(StringIO.new('plain text'), 'a.txt', 'text/plain') } }

          run_test! do |response|
            expect(response.parsed_body['fields']).to have_key('avatar')
            expect(users(:john).reload.name).not_to eq('바뀌면안됨')
            expect(users(:john).avatar).not_to be_attached
          end
        end

        context '현재 비밀번호 없이 이메일 변경' do
          before { users(:john).avatar.attach(io: StringIO.new(png), filename: 'a.png', content_type: 'image/png') }
          let(:account_fields) { { email: 'changed@example.com', name: '바뀌면안됨', remove_avatar: '1' } }

          run_test! do |response|
            expect(response.parsed_body['fields']['current_password']).to eq([ I18n.t('errors.messages.blank') ])
            expect(users(:john).reload.unconfirmed_email).to be_nil
            expect(users(:john).name).not_to eq('바뀌면안됨')
            expect(users(:john).avatar).to be_attached
            expect(ActiveStorage::PurgeJob).not_to have_been_enqueued
          end
        end

        context '빈 문자열 현재 비밀번호로 이메일 변경' do
          let(:account_fields) { { email: 'changed@example.com', current_password: '' } }

          run_test! do |response|
            expect(response.parsed_body['fields']['current_password']).to eq([ I18n.t('errors.messages.blank') ])
            expect(users(:john).reload.unconfirmed_email).to be_nil
          end
        end

        context '틀린 현재 비밀번호로 이메일 변경' do
          let(:account_fields) { { email: 'changed@example.com', current_password: 'wrong' } }

          run_test! do |response|
            expect(response.parsed_body['fields']['current_password']).to eq([ I18n.t('errors.messages.invalid') ])
            expect(users(:john).reload.unconfirmed_email).to be_nil
            expect_api_snapshot(response, 'patch_api_v1_account_wrong_password')
          end
        end

        context '지원하지 않는 locale' do
          let(:account_fields) { { locale: 'xx' } }

          run_test! { |response| expect(response.parsed_body['fields']).to have_key('locale') }
        end

        context '아바타 삭제와 함께 저장이 실패하면 아바타 파일이 남는다' do
          before { users(:john).avatar.attach(io: StringIO.new(png), filename: 'a.png', content_type: 'image/png') }
          let(:account_fields) { { remove_avatar: '1', locale: 'xx' } }

          run_test! do |response|
            expect(response.parsed_body['fields']).to have_key('locale')
            blob = users(:john).reload.avatar.blob
            expect(users(:john).avatar).to be_attached
            expect(blob.service.exist?(blob.key)).to be true
            expect(ActiveStorage::PurgeJob).not_to have_been_enqueued
          end
        end

        context '아바타가 파일이 아닌 문자열' do
          let(:account_fields) { { avatar: 'not-a-file' } }

          run_test! do |response|
            expect(response.parsed_body['fields']).to have_key('avatar')
            expect(users(:john).reload.avatar).not_to be_attached
          end
        end
      end

      response '401', '인증 실패' do
        schema unauthorized_schema
        let(:Authorization) { nil }

        run_test!
      end

      response '429', '요청 횟수 초과' do
        schema rate_limited_schema
        before do
          # 토큰을 받는 로그인도 rate limit을 거치므로 이 API의 키만 한도를 넘긴다.
          allow(Rails.cache).to receive(:increment).and_call_original
          allow(Rails.cache).to receive(:increment).with(/account-update-user:#{users(:john).id}\z/, any_args).and_return(100)
        end

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'rate_limited', 'message' => I18n.t('auth.rate_limited'))
        end
      end
    end
  end

  path '/api/v1/account/password' do
    put '비밀번호 변경' do
      tags 'Account'
      description '현재 비밀번호를 확인한 뒤 바꿉니다. 쿠키 세션 요청은 성공해도 로그인 세션이 유지됩니다. 사용자 기준 15분 10회로 제한합니다.'
      consumes 'application/json'
      produces 'application/json'
      security [ { cookie_auth: [] }, { bearer_auth: [] } ]
      parameter name: :body, in: :body, required: true,
                schema: {
                  type: :object,
                  properties: {
                    user: {
                      type: :object,
                      properties: {
                        current_password: { type: :string }, password: { type: :string }, password_confirmation: { type: :string }
                      },
                      required: %w[current_password password password_confirmation]
                    }
                  },
                  required: %w[user]
                }

      let(:Authorization) { auth_token(users(:john)) }
      let(:body) { { user: { current_password: 'password', password: 'newpassword1', password_confirmation: 'newpassword1' } } }

      response '200', '변경됨' do
        schema redirect_schema

        run_test! do |response|
          expect(response.parsed_body).to eq('redirect_to' => '/account/edit')
          expect(response.headers['Cache-Control']).to eq('no-store')
          expect(flash[:notice]).to eq(I18n.t('devise.registrations.updated'))
          expect(users(:john).reload.valid_password?('newpassword1')).to be true
          expect_api_snapshot(response, 'put_api_v1_account_password_success')
        end
      end

      response '422', '검증 실패' do
        schema validation_schema

        context '현재 비밀번호 불일치' do
          let(:body) { { user: { current_password: 'wrong', password: 'newpassword1', password_confirmation: 'newpassword1' } } }

          run_test! do |response|
            expect(response.parsed_body['fields']).to have_key('current_password')
            expect(users(:john).reload.valid_password?('password')).to be true
            expect_api_snapshot(response, 'put_api_v1_account_password_wrong_password')
          end
        end

        context '새 비밀번호 공백' do
          let(:body) { { user: { current_password: 'password', password: '   ', password_confirmation: '   ' } } }

          run_test! do |response|
            expect(response.parsed_body['fields']).to have_key('password')
            expect(users(:john).reload.valid_password?('password')).to be true
          end
        end

        context '비밀번호 확인 불일치' do
          let(:body) { { user: { current_password: 'password', password: 'newpassword1', password_confirmation: 'different1' } } }

          run_test! do |response|
            expect(response.parsed_body['fields']).to have_key('password_confirmation')
            expect(users(:john).reload.valid_password?('password')).to be true
          end
        end
      end

      response '401', '인증 실패' do
        schema unauthorized_schema
        let(:Authorization) { nil }

        run_test! { |response| expect_api_snapshot(response, 'put_api_v1_account_password_unauthorized') }
      end

      response '429', '요청 횟수 초과' do
        schema rate_limited_schema
        before do
          # 토큰을 받는 로그인도 rate limit을 거치므로 이 API의 키만 한도를 넘긴다.
          allow(Rails.cache).to receive(:increment).and_call_original
          allow(Rails.cache).to receive(:increment).with(/account-password-user:#{users(:john).id}\z/, any_args).and_return(100)
        end

        run_test! do |response|
          expect(response.parsed_body).to eq('error' => 'rate_limited', 'message' => I18n.t('auth.rate_limited'))
        end
      end
    end
  end

  # 쿠키 세션은 CSRF 보호가 꺼진 테스트 환경에서 요청 단위로 켜서 확인한다.
  describe '쿠키 세션 CSRF' do
    include Devise::Test::IntegrationHelpers

    around do |example|
      original = ActionController::Base.allow_forgery_protection
      ActionController::Base.allow_forgery_protection = true
      example.run
    ensure
      ActionController::Base.allow_forgery_protection = original
    end

    let(:avatar_params) { { user: { name: '쿠키이름', avatar: png_upload.call } } }

    it '토큰 없는 multipart PATCH는 거부된다' do
      sign_in users(:john)
      patch '/api/v1/account', params: avatar_params, headers: { 'Accept' => 'application/json' }

      expect(response).to have_http_status(:unprocessable_content)
      expect(users(:john).reload.name).not_to eq('쿠키이름')
    end

    it '세션의 토큰을 X-CSRF-Token으로 실으면 multipart PATCH가 200이다' do
      get new_user_session_path # 로그인 셸 head가 세션의 csrf-token을 싣는다.
      token = css_select('meta[name=csrf-token]').first['content']
      sign_in users(:john)
      patch '/api/v1/account', params: avatar_params, headers: { 'Accept' => 'application/json', 'X-CSRF-Token' => token }

      expect(response).to have_http_status(:ok)
      expect(users(:john).reload.name).to eq('쿠키이름')
    end

    it 'Bearer multipart PATCH는 토큰 없이 200이다' do
      patch '/api/v1/account', params: avatar_params, headers: { 'Accept' => 'application/json', 'Authorization' => auth_token(users(:john)) }

      expect(response).to have_http_status(:ok)
      expect(users(:john).reload.name).to eq('쿠키이름')
    end

    it 'Bearer 비밀번호 변경은 쿠키 세션을 발급하지 않는다' do
      token = auth_token(users(:john))
      cookies.delete(Rails.application.config.session_options[:key]) # 로그인 응답이 남긴 세션을 지워 비밀번호 변경이 새로 만드는 세션만 본다.
      put '/api/v1/account/password', as: :json, headers: { 'Authorization' => token },
          params: { user: { current_password: 'password', password: 'newpassword1', password_confirmation: 'newpassword1' } }

      expect(response).to have_http_status(:ok)
      expect(session.keys).not_to include('warden.user.user.key') # flash가 세션 쿠키를 쓰므로 Set-Cookie 대신 로그인 키를 본다.
    end

    it '토큰 없는 JSON 비밀번호 PUT은 200이다' do
      sign_in users(:john)
      put '/api/v1/account/password', as: :json,
          params: { user: { current_password: 'password', password: 'newpassword1', password_confirmation: 'newpassword1' } }

      expect(response).to have_http_status(:ok)
      get '/api/v1/account', headers: { 'Accept' => 'application/json' }
      expect(response).to have_http_status(:ok)
    end
  end
end
