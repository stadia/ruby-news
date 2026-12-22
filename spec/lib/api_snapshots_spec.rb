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

  it '상태, 헤더, 값, 자료형, 배열 순서, 누락을 각각 검출하고 원본을 바꾸지 않는다' do
    verify(response, env: { 'UPDATE_SNAPSHOTS' => 'true' })
    original = File.read(snapshot_path)
    [
      response_class.new(201, headers, response.body),
      response_class.new(200, headers.merge('Cache-Control' => 'public'), response.body),
      response_class.new(200, headers, '{"z":[2,3],"a":{"nil":null,"b":true}}'),
      response_class.new(200, headers, '{"z":[2.0,1],"a":{"nil":null,"b":true}}'),
      response_class.new(200, headers, '{"z":[1,2],"a":{"nil":null,"b":true}}'),
      response_class.new(200, headers, '{"z":[2,1],"a":{"b":true}}')
    ].each do |changed|
      expect { verify(changed) }.to raise_error(RSpec::Expectations::ExpectationNotMetError, /snapshot mismatch/)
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

  it '헤더를 제한하고 명시적으로 허용된 토큰은 값 대신 안전한 문자열을 기록한다' do
    secret = 'test-opaque-secret'
    sensitive = response_class.new(200, headers.merge('Authorization' => "Bearer #{secret}", 'Set-Cookie' => secret),
                                   JSON.generate('refresh_token' => secret, 'nested' => { 'ordinary' => 1 }))
    verify(sensitive, redact: [ ['refresh_token'] ], env: { 'UPDATE_SNAPSHOTS' => 'true' })
    original = File.read(snapshot_path)
    expect(original).not_to include(secret, 'Authorization', 'Set-Cookie')
    expect(JSON.parse(original).dig('body', 'refresh_token')).to eq('[REDACTED]')

    sensitive.status = 201
    expect { verify(sensitive, redact: [ ['refresh_token'] ]) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError) { |error| expect(error.message).not_to include(secret) }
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

  it '허용된 토큰이 다른 필드로 복제되어도 기록하지 않는다' do
    echoed = response_class.new(200, headers, '{"refresh_token":"opaque-secret","message":"echo opaque-secret"}')
    expect { verify(echoed, redact: [ [ 'refresh_token' ] ], env: { 'UPDATE_SNAPSHOTS' => 'true' }) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError) { |error| expect(error.message).not_to include('opaque-secret') }
    expect(File.exist?(snapshot_path)).to be(false)
  end

  it '오래된 스냅샷이 민감정보를 담아도 불일치 로그에는 출력하지 않는다' do
    File.write(snapshot_path, '{"password":"old-secret"}')
    expect { verify(response) }
      .to raise_error(RSpec::Expectations::ExpectationNotMetError) { |error| expect(error.message).not_to include('old-secret') }
    expect(File.read(snapshot_path)).to eq('{"password":"old-secret"}')
  end

  it 'redact가 누락·null·자료형 변경을 숨기지 않는다' do
    verify(response_class.new(200, headers, '{"refresh_token":"opaque"}'),
           redact: [ ['refresh_token'] ], env: { 'UPDATE_SNAPSHOTS' => 'true' })
    [ '{}', '{"refresh_token":null}', '{"refresh_token":123}', '{"refresh_token":""}' ].each do |body|
      expect { verify(response_class.new(200, headers, body), redact: [ ['refresh_token'] ]) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError)
    end
  end
end
