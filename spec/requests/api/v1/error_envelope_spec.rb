# frozen_string_literal: true

require 'rails_helper'

# 컨트롤러의 rescue_from 밖에서 끝나는 /api/v1 오류도 같은 봉투(`error` 코드)로 내린다(#1314).
# 운영과 같이 예외를 exceptions_app이 그리도록 show_exceptions를 :all로, 디버그 화면을 끈다.
RSpec.describe 'API V1 Rails·Rack 단계 오류 봉투', type: :request do
  include Devise::Test::IntegrationHelpers

  fixtures :users, :articles, :sites, :fedipub_actors

  let(:json_headers) { { 'Content-Type' => 'application/json', 'Accept' => 'application/json' } }

  around do |example|
    env_config = Rails.application.env_config
    keys = %w[action_dispatch.show_exceptions action_dispatch.show_detailed_exceptions]
    original = env_config.slice(*keys)
    env_config.merge!(keys.zip([ :all, false ]).to_h)
    example.run
  ensure
    env_config.merge!(original)
  end

  def expect_envelope(status, code)
    expect(response).to have_http_status(status)
    expect(response.media_type).to eq('application/json')
    expect(response.parsed_body).to eq('error' => code)
  end

  it '잘못된 JSON 본문은 400 invalid_json' do
    sign_in users(:john)
    post "/api/v1/articles/#{articles(:ruby_article).slug}/like", params: '{"broken', headers: json_headers

    expect_envelope(:bad_request, 'invalid_json')
  end

  it '쿠키 쓰기 요청의 CSRF 거부는 422 invalid_authenticity_token' do
    original = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    sign_in users(:john)
    delete "/api/v1/articles/#{articles(:ruby_article).slug}/like", headers: { 'Accept' => 'application/json' }

    expect_envelope(:unprocessable_content, 'invalid_authenticity_token')
  ensure
    ActionController::Base.allow_forgery_protection = original
  end

  it '/api/v1 아래 없는 경로는 404 not_found' do
    get '/api/v1/no-such-endpoint', headers: { 'Accept' => 'application/json' }

    expect_envelope(:not_found, 'not_found')
  end

  it 'Accept 없이 와도 /api 아래면 JSON 봉투로 내린다' do
    get '/api/v1/no-such-endpoint'

    expect_envelope(:not_found, 'not_found')
  end

  it '처리되지 않은 예외는 500 internal_error이고 내부 정보를 싣지 않는다' do
    allow_any_instance_of(Api::V1::SidebarController).to receive(:show).and_raise(RuntimeError, 'secret detail')
    get '/api/v1/sidebar', headers: { 'Accept' => 'application/json' }

    expect_envelope(:internal_server_error, 'internal_error')
    expect(response.body).not_to include('secret detail')
  end

  it '/api 밖 경로는 기존 오류 화면을 그대로 쓴다' do
    get '/no-such-page'

    expect(response).to have_http_status(:not_found)
    expect(response.media_type).to eq('text/html')
  end
end
