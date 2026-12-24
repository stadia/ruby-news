# typed: false
# frozen_string_literal: true

require 'rails_helper'
require 'open3'
require 'puma'
require_relative '../support/api_parity'

RSpec.describe ApiParity do
  include ApiSnapshots

  fixtures :articles, :users, :sites, :fedipub_actors

  let(:detail) { 'get_api_v1_articles_slug_detail' }
  let(:not_found) { 'get_api_v1_articles_slug_not_found' }

  def serve(app)
    server = Puma::Server.new(app, nil, log_writer: Puma::LogWriter.null)
    server.add_tcp_listener('127.0.0.1', 0)
    server.run
    yield "http://127.0.0.1:#{server.connected_ports.first}"
  ensure
    server&.stop(true)
  end

  # 스냅샷 그대로 답하는 서버. 블록에서 envelope를 바꿔 어긋난 구현을 흉내 낸다.
  def replica(name)
    envelope = JSON.parse(File.read(File.join(ApiSnapshots::DIRECTORY, "#{name}.json")))
    yield envelope if block_given?
    ->(_env) { [ envelope['status'], envelope['headers'], [ JSON.generate(envelope['body']) ] ] }
  end

  def run(base_url, *names)
    out = StringIO.new
    [ described_class.run(base_url, names, out:), out.string ]
  end

  it 'HTTP로 띄운 Rails가 모든 시나리오를 통과하고 명령의 종료 코드는 0이다' do
    fix_snapshot_article_times
    articles(:ruby_article).update_columns(summary_body: "## 성능 향상\n\nYJIT 개선")

    serve(Rails.application) do |url|
      output, status = Open3.capture2e(Rails.root.join('bin/api-parity').to_s, url)

      expect(output).to include("PASS #{detail}", "PASS #{not_found}")
      expect(status.exitstatus).to eq(0)
    end
  end

  it '하나라도 다르면 명령의 종료 코드가 0이 아니다' do
    serve(replica(not_found)) do |url|
      output, status = Open3.capture2e(Rails.root.join('bin/api-parity').to_s, url)

      expect(output).to include("FAIL #{detail}", "PASS #{not_found}")
      expect(status.exitstatus).to eq(1)
    end
  end

  it '상태·헤더·본문의 차이를 각각 검출한다' do
    {
      'status' => ->(envelope) { envelope['status'] = 201 },
      'headers' => ->(envelope) { envelope['headers']['cache-control'] = 'public' },
      'body' => ->(envelope) { envelope['body']['article']['likers_count'] = '0' }
    }.each do |part, change|
      serve(replica(detail, &change)) do |url|
        passed, output = run(url, detail)

        expect(passed).to be(false)
        expect(output).to include("(differs in: #{part})")
      end
    end
  end

  it '실패 출력에 응답의 민감정보 원문을 남기지 않는다' do
    app = lambda do |_env|
      headers = { 'content-type' => 'application/json; charset=utf-8', 'set-cookie' => [ 'a=first-secret', 'b=second-secret' ] }
      [ 200, headers, [ JSON.generate('refresh_token' => 'body-secret', 'echo' => 'second-secret') ] ]
    end

    serve(app) do |url|
      passed, output = run(url, detail)

      expect(passed).to be(false)
      expect(output).not_to include('first-secret', 'second-secret', 'body-secret')
    end
  end

  it '여러 Set-Cookie 중 뒤쪽 값이 본문에 복제되어도 거부한다' do
    app = lambda do |_env|
      headers = { 'content-type' => 'application/json; charset=utf-8', 'set-cookie' => [ 'a=first-secret', 'b=second-secret' ] }
      [ 200, headers, [ JSON.generate('echo' => 'second-secret') ] ]
    end

    serve(app) { |url| expect(run(url, detail).last).to include('unexpected sensitive value') }
  end

  it '접속할 수 없거나 요청 파일이 없으면 통과로 처리하지 않는다' do
    closed_url = serve(replica(detail)) { |url| url }

    expect(run(closed_url, detail)).to match([ false, /request failed: Errno::ECONNREFUSED/ ])
    expect(run(closed_url, 'get_api_v1_missing')).to match([ false, /missing request/ ])
  end

  it '요청 파일에 모르는 항목이 있으면 무시하지 않고 실패한다' do
    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "#{detail}.json"), '{"method":"GET","path":"/","body":{}}')
      stub_const('ApiSnapshots::REQUEST_DIRECTORY', directory)

      expect(run('http://127.0.0.1:1', detail)).to match([ false, /unsupported request keys: body/ ])
    end
  end

  it 'RSpec이 보낸 요청이 요청 파일과 다르면 스냅샷 검증이 실패한다' do
    request = Data.define(:request_method, :fullpath, :headers)
    response = Data.define(:request)
    actual = request.new('GET', '/api/v1/articles/ruby-3-4-features', { 'accept' => 'application/json' })

    expect { expect_same_request(response.new(actual), detail) }.not_to raise_error
    [ { request_method: 'POST' }, { fullpath: '/api/v1/articles/other' }, { headers: {} } ].each do |change|
      expect { expect_same_request(response.new(actual.with(**change)), detail) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, /request mismatch/)
    end
  end
end
