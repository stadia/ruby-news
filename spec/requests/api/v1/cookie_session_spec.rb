# frozen_string_literal: true

require 'rails_helper'

# SPA는 Devise 세션 쿠키로 API를 호출한다. 테스트 환경은 CSRF 보호가 꺼져 있어 요청 단위로 켠다.
RSpec.describe 'API V1 쿠키 세션 인증과 CSRF', type: :request do
  include Devise::Test::IntegrationHelpers

  fixtures :users, :articles, :sites, :fedipub_actors

  let(:like_path) { "/api/v1/articles/#{articles(:ruby_article).slug}/like" }
  let(:json_headers) { { 'Content-Type' => 'application/json', 'Accept' => 'application/json' } }

  around do |example|
    original = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    example.run
  ensure
    ActionController::Base.allow_forgery_protection = original
  end

  before { sign_in users(:john) }

  it '쿠키 세션 + JSON Content-Type POST(본문 {})는 201' do
    post like_path, params: '{}', headers: json_headers
    expect(response).to have_http_status(:created)
  end

  it '쿠키 세션 + JSON Content-Type DELETE(본문 없음)는 200' do
    post like_path, params: '{}', headers: json_headers
    delete like_path, headers: json_headers
    expect(response).to have_http_status(:ok)
  end

  it '쿠키 세션 + Content-Type 없는 DELETE는 CSRF로 거부된다' do
    post like_path, params: '{}', headers: json_headers
    delete like_path, headers: { 'Accept' => 'application/json' }
    expect(response).to have_http_status(:unprocessable_entity)
  end

  # 외부 사이트의 HTML 폼이 보낼 수 있는 Content-Type은 CSRF 면제 대상이 아니다.
  it '쿠키 세션 + 폼 Content-Type POST는 CSRF로 거부된다' do
    [ 'application/x-www-form-urlencoded', 'text/plain' ].each do |content_type|
      post like_path, params: '{}', headers: { 'Content-Type' => content_type, 'Accept' => 'application/json' }
      expect(response).to have_http_status(:unprocessable_entity), content_type
    end
  end

  it 'GET /api/v1/account는 쿠키 세션이면 200, 없으면 401' do
    get '/api/v1/account', headers: { 'Accept' => 'application/json' }
    expect(response).to have_http_status(:ok)

    sign_out users(:john)
    get '/api/v1/account', headers: { 'Accept' => 'application/json' }
    expect(response).to have_http_status(:unauthorized)
  end
end
