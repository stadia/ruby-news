# typed: false
# frozen_string_literal: true

require 'spec_helper'
require 'tmpdir'
require_relative '../support/api_snapshots'

RSpec.describe ApiSnapshots do
  let(:response_class) { Struct.new(:status, :headers, :body) }
  let(:headers) { { 'Content-Type' => 'application/json; charset=utf-8', 'Cache-Control' => 'no-store' } }
  let(:response) { response_class.new(200, headers, '{"z":[2,1],"a":{"nil":null,"b":true}}') }
  let(:name) { 'get_api_v1_example_success' }

  around do |example|
    Dir.mktmpdir('api-snapshots') do |directory|
      @directory = directory
      example.run
    end
  end

  def verify(response, env: {}, **options)
    described_class.verify!(response, name, directory: @directory, env:, **options)
  end

  def snapshot_path
    File.join(@directory, "#{name}.json")
  end

  it '키만 재귀적으로 정렬하고 배열 순서와 null은 보존한다' do
    verify(response, env: { 'UPDATE_SNAPSHOTS' => 'true' })
    original = File.read(snapshot_path)
    expect(JSON.parse(original)).to eq(
      'status' => 200, 'headers' => { 'content-type' => 'application/json; charset=utf-8', 'cache-control' => 'no-store' },
      'body_kind' => 'json', 'body' => { 'a' => { 'b' => true, 'nil' => nil }, 'z' => [ 2, 1 ] }
    )
    expect(original.index('"a"')).to be < original.index('"z"')
    expect(original.index('"b"')).to be < original.index('"nil"')
    reordered = response_class.new(200, headers, '{"a":{"b":true,"nil":null},"z":[2,1]}')
    verify(reordered)
    expect(File.read(snapshot_path)).to eq(original)
  end

  it '상태, 헤더, 값, 자료형, 배열 순서, 누락을 각각 검출하고 불일치 범주만 알린다' do
    verify(response, env: { 'UPDATE_SNAPSHOTS' => 'true' })
    original = File.read(snapshot_path)
    [
      [ response_class.new(201, headers, response.body), /differs in: status\)/ ],
      [ response_class.new(200, headers.merge('Cache-Control' => 'public'), response.body), /differs in: headers\)/ ],
      [ response_class.new(200, headers, '{"z":[2,3],"a":{"nil":null,"b":true}}'), /differs in: body\)/ ],
      [ response_class.new(200, headers, '{"z":[2.0,1],"a":{"nil":null,"b":true}}'), /differs in: body\)/ ],
      [ response_class.new(200, headers, '{"z":[1,2],"a":{"nil":null,"b":true}}'), /differs in: body\)/ ],
      [ response_class.new(200, headers, '{"z":[2,1],"a":{"b":true}}'), /differs in: body\)/ ],
      [ response_class.new(200, headers, ''), /differs in: body_kind, body\)/ ]
    ].each do |changed, expected_category|
      expect { verify(changed) }.to raise_error(RSpec::Expectations::ExpectationNotMetError) do |error|
        expect(error.message).to match(/snapshot mismatch: #{name}\.json/)
        expect(error.message).to match(expected_category)
        expect(error.message).not_to include('public', '"z"')
      end
      expect(File.read(snapshot_path)).to eq(original)
    end
  end

  it '기본 및 false 갱신 모드에서는 삭제된 파일을 다시 만들지 않는다' do
    verify(response, env: { 'UPDATE_SNAPSHOTS' => 'true' })
    File.delete(snapshot_path)
    [ {}, { 'UPDATE_SNAPSHOTS' => 'false' }, { 'CI' => 'true' } ].each do |env|
      expect { verify(response, env:) }.to raise_error(RSpec::Expectations::ExpectationNotMetError, /missing snapshot/)
      expect(File.exist?(snapshot_path)).to be(false)
    end
  end

  it 'CI에서는 명시적 갱신도 거부하고 기존 파일을 바꾸지 않는다' do
    verify(response, env: { 'UPDATE_SNAPSHOTS' => 'true' })
    original = File.read(snapshot_path)
    %w[CI GITHUB_ACTIONS].each do |key|
      expect { verify(response, env: { key => 'true', 'UPDATE_SNAPSHOTS' => 'true' }) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, /disabled in CI/)
      expect(File.read(snapshot_path)).to eq(original)
    end
  end

  it '명시적 로컬 갱신으로만 변경할 수 있다' do
    verify(response, env: { 'UPDATE_SNAPSHOTS' => 'true' })
    changed = response_class.new(201, headers, response.body)
    verify(changed, env: { 'UPDATE_SNAPSHOTS' => 'true' })
    verify(changed)
    expect(JSON.parse(File.read(snapshot_path)).fetch('status')).to eq(201)
  end

  it '빈 본문과 JSON null 및 Markdown 원문을 구분한다' do
    [
      [ 204, {}, '', 'empty', nil ],
      [ 200, headers, 'null', 'json', nil ],
      [ 200, { 'Content-Type' => 'text/markdown' }, "# Ruby\n", 'text', "# Ruby\n" ]
    ].each do |status, response_headers, body, kind, expected|
      verify(response_class.new(status, response_headers, body), env: { 'UPDATE_SNAPSHOTS' => 'true' })
      expect(JSON.parse(File.read(snapshot_path))).to include('body_kind' => kind, 'body' => expected)
    end
  end

  it '헤더를 제한하고 인증·쿠키·허용 토큰을 독립적으로 보호한다' do
    auth_secret = 'auth-opaque-secret'
    cookie_secret = 'cookie-opaque-secret'
    refresh_secret = 'refresh-opaque-secret'
    sensitive_headers = headers.merge(
      'Authorization' => "Bearer #{auth_secret}",
      'Set-Cookie' => "app_sid=#{cookie_secret}; HttpOnly; Path=/"
    )
    sensitive = response_class.new(
      200, sensitive_headers,
      JSON.generate('refresh_token' => refresh_secret, 'nested' => { 'ordinary' => 1 })
    )
    verify(sensitive, redact: [ [ 'refresh_token' ] ], env: { 'UPDATE_SNAPSHOTS' => 'true' })
    original = File.read(snapshot_path)
    expect(original).not_to include(auth_secret, cookie_secret, refresh_secret, 'Authorization', 'Set-Cookie')
    expect(JSON.parse(original).dig('body', 'refresh_token')).to eq('[REDACTED]')

    sensitive.status = 201
    expect { verify(sensitive, redact: [ [ 'refresh_token' ] ]) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError) do |error|
        expect(error.message).to include('differs in: status')
        expect(error.message).not_to include(auth_secret, cookie_secret, refresh_secret)
      end
    expect(File.read(snapshot_path)).to eq(original)
  end

  it '비밀 필드, 서명 URL 및 파싱 실패는 원문 없이 거부한다' do
    [
      '{"nested":[{"webhook_token":"sensitive-value"}]}',
      '{"url":"https://example.test/?X-Amz-Signature=sensitive-value"}',
      '{"url":"/rails/active_storage/blobs/redirect/sensitive-value/a.png"}',
      '{"url":"https://discord.com/api/webhooks/1/sensitive-value"}',
      '{"broken":"sensitive-value"'
    ].each do |body|
      sensitive = response_class.new(200, headers, body)
      expect { verify(sensitive, env: { 'UPDATE_SNAPSHOTS' => 'true' }) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError) { |error| expect(error.message).not_to include('sensitive-value') }
      expect(File.exist?(snapshot_path)).to be(false)
    end
  end

  it '422 validation_failed의 허용된 fields 키와 공개 오류 문구만 예외로 허용한다' do
    json = { 'content-type' => 'application/json' }
    update = { env: { 'UPDATE_SNAPSHOTS' => 'true' } }
    valid_body = '{"error":"validation_failed","fields":{"current_password":["올바르지 않은 값입니다"]},"messages":["현재 비밀번호 올바르지 않은 값입니다"]}'

    [
      [ 200, valid_body ],
      [ 422, '{"fields":{"current_password":["올바르지 않은 값입니다"]}}' ],
      [ 422, '{"error":"other_error","fields":{"current_password":["올바르지 않은 값입니다"]},"messages":["x"]}' ],
      [ 422, '{"error":"validation_failed","fields":{"api_key":["올바르지 않은 값입니다"]},"messages":["x"]}' ],
      [ 422, '{"error":"validation_failed","fields":{"current_password":["synthetic-secret-value"]},"messages":["x"]}' ],
      [ 422, '{"error":"validation_failed","fields":{"password":"synthetic-secret-value"},"messages":["x"]}' ],
      [ 422, '{"error":"validation_failed","fields":{"password":[{"value":"synthetic-secret-value"}]},"messages":["x"]}' ],
      [ 422, '{"error":"validation_failed","password":["올바르지 않은 값입니다"],"messages":["x"]}' ],
      [ 422, '{"error":"validation_failed","user":{"fields":{"password":["올바르지 않은 값입니다"]}},"messages":["x"]}' ]
    ].each do |status, body|
      expect { verify(response_class.new(status, json, body), **update) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError) do |error|
          expect(error.message).to eq('unexpected sensitive field in snapshot')
          expect(error.message).not_to include('synthetic-secret-value')
        end
      expect(File.exist?(snapshot_path)).to be(false)
    end

    expect { verify(response_class.new(422, json, valid_body), **update) }.not_to raise_error
  end

  it '허용된 토큰이나 인증·쿠키 헤더 값이 본문에 복제되어도 기록하지 않는다' do
    [
      [ headers, '{"refresh_token":"refresh-echo-secret","message":"echo refresh-echo-secret"}',
        [ [ 'refresh_token' ] ], 'refresh-echo-secret' ],
      [ headers.merge('Authorization' => 'Bearer auth-echo-secret'), '{"message":"echo auth-echo-secret"}',
        [], 'auth-echo-secret' ],
      [ headers.merge('Set-Cookie' => 'app_sid=cookie-echo-secret; HttpOnly; Path=/'), '{"message":"echo cookie-echo-secret"}',
        [], 'cookie-echo-secret' ]
    ].each do |case_headers, body, redact, secret|
      echoed = response_class.new(200, case_headers, body)
      expect { verify(echoed, redact:, env: { 'UPDATE_SNAPSHOTS' => 'true' }) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError) { |error| expect(error.message).not_to include(secret) }
      expect(File.exist?(snapshot_path)).to be(false)
    end
  end

  it '오래된 스냅샷이 민감정보를 담아도 불일치 로그에는 출력하지 않는다' do
    File.write(snapshot_path, '{"password":"old-secret"}')
    expect { verify(response) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError) { |error| expect(error.message).not_to include('old-secret', 'password') }
    expect(File.read(snapshot_path)).to eq('{"password":"old-secret"}')
  end

  it 'redact가 누락·null·자료형 변경을 숨기지 않는다' do
    verify(response_class.new(200, headers, '{"refresh_token":"opaque"}'),
           redact: [ [ 'refresh_token' ] ], env: { 'UPDATE_SNAPSHOTS' => 'true' })
    [ '{}', '{"refresh_token":null}', '{"refresh_token":123}', '{"refresh_token":""}' ].each do |body|
      expect { verify(response_class.new(200, headers, body), redact: [ [ 'refresh_token' ] ]) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError)
    end
  end

  it 'post의 slug와 permalink를 함께 치환할 때 형식과 링크 일치를 먼저 확인한다' do
    redact = [ %w[post slug], %w[post permalink] ]
    update = { env: { 'UPDATE_SNAPSHOTS' => 'true' } }
    valid = response_class.new(201, headers, '{"post":{"slug":"abc-123","permalink":"/posts/abc-123"}}')

    expect { verify(valid, redact:, **update) }.not_to raise_error
    [
      '{"post":{"slug":"abc-123","permalink":"/posts/other-456"}}',
      '{"post":{"slug":"abc-123","permalink":"/wrong/abc-123"}}',
      '{"post":{"slug":"bad/slug","permalink":"/posts/bad/slug"}}'
    ].each do |body|
      expect { verify(response_class.new(201, headers, body), redact:, **update) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, 'unexpected post permalink for redacted slug')
    end
  end

  it 'expect_same_request는 Bearer·익명 요청에 세션 쿠키가 섞이면 거부한다' do
    helper = Class.new { include ApiSnapshots }.new
    request_class = Struct.new(:request_method, :original_fullpath, :headers, :raw_post)
    response_with_request = Struct.new(:request)
    expected_bearer = { 'method' => 'GET', 'path' => '/api/v1/feed', 'headers' => { 'accept' => 'application/json' }, 'auth' => 'bearer' }
    expected_anon = { 'method' => 'GET', 'path' => '/api/v1/feed', 'headers' => { 'accept' => 'application/json' } }
    expected_session = { 'method' => 'GET', 'path' => '/api/v1/home', 'headers' => { 'accept' => 'application/json' }, 'auth' => 'session' }

    clean_bearer = response_with_request.new(request_class.new('GET', '/api/v1/feed', { 'accept' => 'application/json', 'authorization' => 'Bearer tok' }, ''))
    expect { helper.expect_same_request(clean_bearer, 'bearer', expected: expected_bearer) }.not_to raise_error

    cookie_bearer = response_with_request.new(request_class.new('GET', '/api/v1/feed', { 'accept' => 'application/json', 'authorization' => 'Bearer tok', 'cookie' => '_session=abc' }, ''))
    expect { helper.expect_same_request(cookie_bearer, 'bearer', expected: expected_bearer) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, 'request mismatch: bearer.json')

    cookie_anon = response_with_request.new(request_class.new('GET', '/api/v1/feed', { 'accept' => 'application/json', 'cookie' => '_session=abc' }, ''))
    expect { helper.expect_same_request(cookie_anon, 'anon', expected: expected_anon) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, 'request mismatch: anon.json')

    bearer_session = response_with_request.new(request_class.new('GET', '/api/v1/home', { 'accept' => 'application/json', 'authorization' => 'Bearer tok' }, ''))
    expect { helper.expect_same_request(bearer_session, 'session', expected: expected_session) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError, 'request mismatch: session.json')
  end
end
