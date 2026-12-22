# frozen_string_literal: true

require 'rails_helper'
require_relative '../../../support/api_snapshots'

# 컨트롤러의 rescue_from 밖에서 끝나는 /api/v1 오류도 같은 봉투(`error` 코드)로 내린다(#1314).
# 운영과 같이 예외를 exceptions_app이 그리도록 show_exceptions를 :all로, 디버그 화면을 끈다.
RSpec.describe 'API V1 Rails·Rack 단계 오류 봉투', type: :request do
  include ApiSnapshots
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
    expect_api_snapshot(response, 'post_api_v1_articles_slug_like_invalid_json')
  end

  it '쿠키 쓰기 요청의 CSRF 거부는 422 invalid_authenticity_token' do
    original = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
    sign_in users(:john)
    delete "/api/v1/articles/#{articles(:ruby_article).slug}/like", headers: { 'Accept' => 'application/json' }

    expect_envelope(:unprocessable_content, 'invalid_authenticity_token')
    expect_api_snapshot(response, 'delete_api_v1_articles_slug_like_invalid_csrf')
  ensure
    ActionController::Base.allow_forgery_protection = original
  end

  it '/api/v1 아래 없는 경로는 404 not_found' do
    get '/api/v1/no-such-endpoint', headers: { 'Accept' => 'application/json' }

    expect_envelope(:not_found, 'not_found')
    expect_api_snapshot(response, 'get_api_v1_unknown_not_found')
  end

  it 'Accept 없이 와도 /api 아래면 JSON 봉투로 내린다' do
    get '/api/v1/no-such-endpoint'

    expect_envelope(:not_found, 'not_found')
  end

  it '처리되지 않은 예외는 500 internal_error이고 내부 정보를 싣지 않는다' do
    allow(Tag).to receive(:for_sidebar).and_raise(RuntimeError, 'secret detail')
    # 예외 보고는 exceptions_app 바깥(Executor)이 맡는다는 전제를 함께 지킨다.
    expect(Rails.error).to receive(:report).with(an_instance_of(RuntimeError), any_args).at_least(:once).and_call_original
    get '/api/v1/sidebar', headers: { 'Accept' => 'application/json' }

    expect_envelope(:internal_server_error, 'internal_error')
    expect_api_snapshot(response, 'get_api_v1_sidebar_internal_error')
    expect(response.body).not_to include('secret detail')
  end

  it 'HEAD 요청에는 본문을 싣지 않는다' do
    head '/api/v1/no-such-endpoint'

    expect(response).to have_http_status(:not_found)
    expect(response.media_type).to eq('application/json')
    expect(response.body).to be_empty
    expect_api_snapshot(response, 'head_api_v1_unknown_not_found')
  end

  it '/api 밖 경로는 기존 오류 화면을 그대로 쓴다' do
    get '/no-such-page'

    expect(response).to have_http_status(:not_found)
    expect(response.media_type).to eq('text/html')
  end

  it '/api로 시작하기만 하는 경로(/apix)는 /api 아래로 보지 않는다' do
    get '/apix'

    expect(response).to have_http_status(:not_found)
    expect(response.media_type).to eq('text/html')
  end
end

RSpec.describe ApiExceptions do
  describe '.error_code' do
    it '상태만으로 못 가르는 예외는 CODES의 코드' do
      expect(described_class.error_code(ActionController::InvalidAuthenticityToken.new, 422)).to eq('invalid_authenticity_token')
    end

    it '500은 internal_error' do
      expect(described_class.error_code(RuntimeError.new, 500)).to eq('internal_error')
    end

    it '그 밖의 상태는 Rack 상태 이름' do
      expect(described_class.error_code(ActionController::BadRequest.new, 400)).to eq('bad_request')
      expect(described_class.error_code(nil, 405)).to eq('method_not_allowed')
    end

    it 'Rack에 이름이 없는 상태는 error' do
      expect(described_class.error_code(nil, 499)).to eq('error')
    end
  end
end
