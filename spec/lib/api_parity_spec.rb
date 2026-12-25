# typed: false
# frozen_string_literal: true

require 'rails_helper'
require 'open3'
require 'puma'
require 'socket'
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

  def run(base_url, *names, database_url: nil)
    out = StringIO.new
    [ described_class.run(base_url, names, database_url:, out:), out.string ]
  end

  # 일반 RSpec 자식 프로세스가 셸의 PARITY_DATABASE_URL을 상속하지 않게 비운다.
  def capture_cli(*args, env: {}, bin: 'bin/api-parity')
    Open3.capture2e({ 'PARITY_DATABASE_URL' => nil }.merge(env), Rails.root.join(bin).to_s, *args)
  end

  it 'HTTP로 띄운 Rails가 시나리오를 통과하고 명령의 종료 코드는 0이다' do
    fix_snapshot_article_times
    articles(:ruby_article).update_columns(summary_body: "## 성능 향상\n\nYJIT 개선")

    serve(Rails.application) do |url|
      output, status = capture_cli(url, detail, not_found)

      expect(output).to include("PASS #{detail}", "PASS #{not_found}")
      expect(status.exitstatus).to eq(0)
    end
  end

  it '하나라도 다르면 명령의 종료 코드가 0이 아니다' do
    serve(replica(not_found)) do |url|
      output, status = capture_cli(url, detail, not_found)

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

  it '잘못되거나 로컬이 아닌 base URL은 첫 요청 없이 종료 코드 2로 거부한다' do
    [
      'http://127.0.0.1:bad-secret',
      'http://user:url-secret@127.0.0.1:3000',
      'http://127.0.0.1:99999',
      'https://ruby-news.kr',
      'http://example.com:3000',
      'ftp://127.0.0.1:3000'
    ].each do |bad_url|
      output, status = capture_cli(bad_url)

      expect(status.exitstatus).to eq(2)
      expect(output).to include('usage: bin/api-parity')
      expect(output).not_to include('bad-secret', 'url-secret', 'ruby-news.kr', 'example.com')
      expect(run(bad_url, detail)).to match([ false, /invalid base URL/ ])
    end
  end

  it '비정상 Content-Length 헤더 응답에서도 헤더 원문을 노출하지 않고 실패 처리한다' do
    server = TCPServer.new('127.0.0.1', 0)
    port = server.addr[1]
    thread = Thread.new do
      socket = server.accept
      loop do
        line = socket.gets
        break if line.nil? || line == "\r\n"
      end
      socket.write("HTTP/1.1 200 OK\r\nContent-Length: bad-header-secret\r\nConnection: close\r\n\r\n{}")
      socket.close
    end

    passed, output = run("http://127.0.0.1:#{port}", detail)

    expect(passed).to be(false)
    expect(output).to include('request failed: Net::HTTPHeaderSyntaxError')
    expect(output).not_to include('bad-header-secret')
  ensure
    thread&.join(2)
    server&.close
  end

  it '잘못된 요청 파일·상태 파일·시나리오명은 DB 초기화와 네트워크 요청 전에 원문 없이 실패한다' do
    received = 0
    app = lambda do |env|
      received += 1
      replica(not_found).call(env)
    end
    invalid_cases = {
      '[]' => 'invalid request structure',
      'null' => 'invalid request structure',
      '{"method":"GET","path":"/api/v1/x","headers":{},"secret_key":"v"}' => 'unsupported request keys',
      '{"method":"TRACE","path":"/api/v1/x","headers":{}}' => 'unsupported request method',
      '{"method":"GET","path":"http://evil.example/api/v1/x","headers":{}}' => 'invalid request path',
      '{"method":"GET","path":"//evil.example/api/v1/x","headers":{}}' => 'invalid request path',
      '{"method":"GET","path":"/api/v1/../../admin","headers":{}}' => 'request origin mismatch',
      '{"method":"GET","path":"/api/v1/x","headers":null}' => 'invalid request headers',
      '{"method":"GET","path":"/api/v1/x","headers":{"accept":123}}' => 'invalid request headers',
      '{"method":"GET","path":"/api/v1/x","headers":{"accept":"json\r\nX-Injected: bad"}}' => 'invalid request headers',
      '{"method":"POST","path":"/api/v1/x","headers":{},"body":{}}' => 'invalid request body',
      '{"method":"GET","path":"/api/v1/x","headers":{},"auth":"secret_auth"}' => 'unsupported request auth',
      '{"method":"GET","path":"/api/v1/x","headers":{},"state":["../secret_state"]}' => 'invalid request state',
      '{"method":"GET","path":"/api/v1/x","headers":{},"expect_headers":{"authorization":"bogus"}}' => 'invalid request expect_headers'
    }
    not_found_source = ApiSnapshots.request_path(not_found)

    serve(app) do |url|
      invalid_cases.each do |payload, expected_error|
        Dir.mktmpdir do |directory|
          File.write(File.join(directory, "#{detail}.json"), payload)
          FileUtils.cp(not_found_source, File.join(directory, "#{not_found}.json"))
          stub_const('ApiSnapshots::REQUEST_DIRECTORY', directory)

          before_count = received
          passed, output = run(url, detail, not_found)

          expect(passed).to be(false)
          expect(output).to include("FAIL #{detail}: #{expected_error}", "PASS #{not_found}")
          expect(output).not_to include('secret_key', 'evil.example', 'X-Injected', 'secret_auth', 'secret_state', 'bogus')
          expect(received - before_count).to eq(1)
        end
      end

      output, status = capture_cli(url, '../secret-scenario', not_found)
      expect(status.exitstatus).to eq(1)
      expect(output).to include('FAIL <invalid>: invalid snapshot name', "PASS #{not_found}")
      expect(output).not_to include('secret-scenario')
    end
  end

  it '누락된 상태 SQL 파일이 있으면 DB를 비우지 않고 시나리오 실패 후 나머지를 계속 검사한다' do
    connection = instance_double(
      PG::Connection,
      db: 'ra-news_parity_test',
      host: '127.0.0.1',
      hostaddr: '127.0.0.1',
      close: nil
    )
    lock_result = instance_double(PG::Result, getvalue: 't')
    allow(PG).to receive(:connect).and_return(connection)
    allow(connection).to receive(:exec_params).and_return(lock_result)
    expect(connection).not_to receive(:transaction)

    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "#{detail}.json"), '{"method":"GET","path":"/api/v1/articles/a","headers":{},"state":["no_such_state"]}')
      stub_const('ApiSnapshots::REQUEST_DIRECTORY', directory)

      passed, output = run('http://127.0.0.1:1', detail, database_url: 'postgres://127.0.0.1:5432/ra-news_parity_test')
      expect(passed).to be(false)
      expect(output).to include("FAIL #{detail}: missing state file")
      expect(output).not_to include('no_such_state')
    end
  end

  it 'HTTP 서버가 요청 파일의 메서드·경로·계약 헤더를 그대로 수신한다' do
    captured = nil
    app = lambda do |env|
      captured = env.slice('REQUEST_METHOD', 'PATH_INFO', 'HTTP_ACCEPT')
      replica(detail).call(env)
    end

    serve(app) do |url|
      expect(run(url, detail).first).to be(true)
      expect(captured).to eq(
        'REQUEST_METHOD' => 'GET',
        'PATH_INFO' => '/api/v1/articles/ruby-3-4-features',
        'HTTP_ACCEPT' => 'application/json'
      )
    end
  end

  it 'RSpec이 보낸 요청이 요청 파일과 다르면 계약 헤더 누락·추가까지 포함해 실패한다' do
    request = Data.define(:request_method, :original_fullpath, :headers, :raw_post)
    response = Data.define(:request)
    actual = request.new('GET', '/api/v1/articles/ruby-3-4-features', { 'accept' => 'application/json' }, '')

    expect { expect_same_request(response.new(actual), detail) }.not_to raise_error
    [
      { request_method: 'POST' },
      { original_fullpath: '/api/v1/articles/other' },
      { headers: {} },
      { headers: { 'accept' => 'application/json', 'content-type' => 'application/json' } },
      { headers: { 'accept' => 'application/json', 'accept-language' => 'ja' } },
      { raw_post: '{}' },
      { headers: { 'accept' => 'application/json', 'authorization' => 'Bearer token' } }
    ].each do |change|
      expect { expect_same_request(response.new(actual.with(**change)), detail) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, /request mismatch/)
    end

    Dir.mktmpdir do |directory|
      File.write(File.join(directory, "#{detail}.json"), '{"method":"GET","path":"/api/v1/articles/ruby-3-4-features","headers":{}}')
      stub_const('ApiSnapshots::REQUEST_DIRECTORY', directory)

      expect { expect_same_request(response.new(actual), detail) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, /request mismatch/)
    end
  end

  it '모든 스냅샷은 요청 파일이 있거나 HTTP로 재현할 수 없는 시나리오다' do
    names = ->(directory) { Dir.children(directory).map { |file| File.basename(file, '.json') } }

    # 제외 사유는 docs/api-snapshots.md에 적는다.
    expect(names.call(ApiSnapshots::DIRECTORY) - names.call(ApiSnapshots::REQUEST_DIRECTORY)).to contain_exactly(
      'get_api_v1_sidebar_internal_error', 'post_api_v1_auth_login_rate_limited', 'post_api_v1_auth_signup_rate_limited',
      'post_api_v1_articles_rate_limited',
      'get_api_v1_auth_oauth_signup_success', 'post_api_v1_auth_oauth_signup_created', 'post_api_v1_auth_oauth_signup_invalid',
      'get_api_v1_blog_drafts_key_success', 'post_api_v1_blog_drafts_stash_failed'
    )
    expect(names.call(ApiSnapshots::REQUEST_DIRECTORY) - names.call(ApiSnapshots::DIRECTORY)).to be_empty
  end

  it '일반 테스트 DB(ra-news_test)와 비전용 DB는 초기화를 거부하고 기존 데이터를 건드리지 않는다' do
    normal_test_url = ENV.fetch('TEST_DATABASE_URL', 'postgres://localhost:5432/ra-news_test')
    before_count = Article.count

    expect(run('http://127.0.0.1:1', detail, database_url: normal_test_url))
      .to match([ false, /refusing to reset a non-parity database/ ])
    expect(Article.count).to eq(before_count)

    output, status = capture_cli(env: { 'PARITY_DATABASE_URL' => normal_test_url }, bin: 'bin/api-parity-rails')
    expect(status.exitstatus).to eq(2)
    expect(output).to include('_parity_test')
    expect(Article.count).to eq(before_count)
  end

  it '실제 연결 주소가 루프백이 아니거나 다른 실행이 잠금을 잡고 있으면 초기화를 거부한다' do
    remote = instance_double(PG::Connection, db: 'news_parity_test', host: 'localhost', hostaddr: '198.51.100.10', close: nil)
    allow(PG).to receive(:connect).and_return(remote)

    expect(run('http://127.0.0.1:1', detail, database_url: 'postgres://localhost:5432/news_parity_test'))
      .to match([ false, /refusing to reset a non-parity database/ ])

    locked_conn = instance_double(PG::Connection, db: 'news_parity_test', host: '127.0.0.1', hostaddr: '127.0.0.1', close: nil)
    allow(PG).to receive(:connect).and_return(locked_conn)
    allow(locked_conn).to receive(:exec_params).and_return(instance_double(PG::Result, getvalue: 'f'))

    expect(run('http://127.0.0.1:1', detail, database_url: 'postgres://127.0.0.1:5432/news_parity_test'))
      .to match([ false, /parity database is locked by another run/ ])
  end

  it '로그인 실패·빈 세션 쿠키·응답 인증 헤더 계약 위반을 원문 없이 거부한다' do
    unauthorized = ->(_env) { [ 401, { 'content-type' => 'application/json' }, [ '{}' ] ] }
    serve(unauthorized) do |url|
      expect(run(url, 'get_api_v1_home_authenticated')).to match([ false, /login failed: 401/ ])
    end

    no_cookie = ->(_env) { [ 200, { 'content-type' => 'application/json' }, [ '{}' ] ] }
    serve(no_cookie) do |url|
      expect(run(url, 'get_api_v1_home_authenticated')).to match([ false, /login returned no session cookie/ ])
    end

    session_with_auth = replica('post_api_v1_auth_login_session') do |envelope|
      envelope['headers']['authorization'] = 'Bearer leaked-token-secret'
      envelope['headers']['set-cookie'] = '_session=ok-cookie; Path=/'
    end
    serve(session_with_auth) do |url|
      passed, output = run(url, 'post_api_v1_auth_login_session')
      expect(passed).to be(false)
      expect(output).to include('response header contract mismatch', '(authorization)')
      expect(output).not_to include('leaked-token-secret')
    end

    token_without_auth = replica('post_api_v1_auth_login_token') do |envelope|
      envelope['body']['refresh_token'] = 'opaque-refresh-secret'
    end
    serve(token_without_auth) do |url|
      passed, output = run(url, 'post_api_v1_auth_login_token')
      expect(passed).to be(false)
      expect(output).to include('response header contract mismatch', '(authorization)')
      expect(output).not_to include('opaque-refresh-secret')
    end
  end

  it 'Rails 부팅 전 외부 TCP 차단 가드가 비루프백 예약 대역 연결을 막는다' do
    script = <<~RUBY
      require_relative 'spec/support/api_parity_rails'
      ApiParityRails.block_external_tcp!
      %i[tcp_socket socket_tcp].each do |mode|
        begin
          mode == :tcp_socket ? TCPSocket.open('192.0.2.1', 80) : Socket.tcp('203.0.113.1', 80)
          abort "expected block for \#{mode}"
        rescue SocketError => e
          abort "unexpected message: \#{e.message}" unless e.message == 'external connection blocked'
        end
      end
      puts 'BLOCKED_OK'
    RUBY

    output, status = Open3.capture2e('ruby', '-e', script, chdir: Rails.root.to_s)

    expect(status.exitstatus).to eq(0)
    expect(output).to include('BLOCKED_OK')
  end

  it 'load_api_state는 열린 로컬 테스트 트랜잭션이 아니면 SQL 실행 전에 거부한다' do
    expect(ApiSnapshots).not_to receive(:load_state!)

    [
      [ instance_double(ActiveRecord::ConnectionAdapters::PostgreSQLAdapter, open_transactions: 0),
        instance_double(PG::Connection, db: 'ra-news_test', host: '127.0.0.1', hostaddr: '127.0.0.1', transaction_status: PG::Constants::PQTRANS_IDLE) ],
      [ instance_double(ActiveRecord::ConnectionAdapters::PostgreSQLAdapter, open_transactions: 1),
        instance_double(PG::Connection, db: 'ra-news_development', host: '127.0.0.1', hostaddr: '127.0.0.1', transaction_status: PG::Constants::PQTRANS_INTRANS) ],
      [ instance_double(ActiveRecord::ConnectionAdapters::PostgreSQLAdapter, open_transactions: 1),
        instance_double(PG::Connection, db: 'ra-news_test', host: 'localhost', hostaddr: '198.51.100.10', transaction_status: PG::Constants::PQTRANS_INTRANS) ]
    ].each do |ar_conn, raw_conn|
      allow(ar_conn).to receive(:raw_connection).and_return(raw_conn)
      allow(ActiveRecord::Base).to receive(:connection).and_return(ar_conn)

      expect { load_api_state(detail) }
        .to raise_error(RSpec::Expectations::ExpectationNotMetError, /outside a local test transaction/)
    end
  end

  it 'load_api_state를 호출한 트랜잭션이 롤백되면 이전 행이 복원된다' do
    sentinel_slug = 'sentinel-before-load-api-state'
    Article.insert!({
      slug: sentinel_slug, title: 'Sentinel', title_ko: '센티넬',
      url: "https://sentinel.example/#{sentinel_slug}", origin_url: "https://sentinel.example/#{sentinel_slug}",
      host: 'sentinel.example', is_related: true, user_id: users(:john).id,
      published_at: Time.current, created_at: Time.current, updated_at: Time.current
    })

    ActiveRecord::Base.transaction(requires_new: true) do
      load_api_state('get_api_v1_articles_tag_keyword_index')
      expect(Article.exists?(slug: sentinel_slug)).to be(false)
      raise ActiveRecord::Rollback
    end

    expect(Article.exists?(slug: sentinel_slug)).to be(true)
  end
end
