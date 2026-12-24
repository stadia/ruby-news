# typed: false
# frozen_string_literal: true

require 'net/http'
require 'pg'
require 'rspec/expectations'
require_relative 'api_snapshots'

# 요청 파일을 base URL에 보내고 응답을 API 스냅샷과 비교한다. Rails를 부팅하지 않는다.
# 비교·민감정보 규칙은 RSpec과 갈라지지 않도록 ApiSnapshots.verify!에 맡긴다.
module ApiParity
  Response = Data.define(:status, :headers, :body)
  STATE_DIRECTORY = File.expand_path('../fixtures/api_states', __dir__).freeze
  LOCAL_HOSTS = %w[localhost 127.0.0.1 ::1].freeze
  NETWORK_ERRORS = [ SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, Net::ProtocolError, Net::HTTPBadResponse ].freeze

  class << self
    # database_url이 있으면 시나리오마다 DB를 비우고 상태 SQL을 넣는다.
    def run(base_url, names, database_url: nil, out: $stdout)
      names = scenario_names if names.empty?
      results = names.map do |name|
        request = ApiSnapshots.read_request!(name)
        reset_database!(database_url, request.fetch('state', [])) if database_url
        # env를 비워 UPDATE_SNAPSHOTS가 있어도 기준 파일을 덮어쓰지 않는다.
        ApiSnapshots.verify!(fetch(base_url, request), name, env: {}, redact: request.fetch('redact', []))
        out.puts "PASS #{name}"
        true
      rescue RSpec::Expectations::ExpectationNotMetError => e
        out.puts "FAIL #{name}: #{e.message}"
        false
      end
      results.any? && results.all?
    end

    private

    def scenario_names
      Dir.children(ApiSnapshots::REQUEST_DIRECTORY).filter_map { |file| file.delete_suffix!('.json') }.sort
    end

    def reset_database!(url, states)
      connection = PG.connect(url)
      # URL이 아니라 실제로 연결된 곳을 검사한다.
      unless connection.db.end_with?('_test') && LOCAL_HOSTS.include?(connection.host)
        ApiSnapshots.fail_snapshot!('refusing to reset a non-test database')
      end

      connection.exec('SET client_min_messages = error; SET search_path = ra_news, public')
      connection.transaction do
        tables = connection.exec(<<~SQL).column_values(0)
          SELECT quote_ident(tablename) FROM pg_tables
          WHERE schemaname = 'ra_news' AND tablename NOT IN ('schema_migrations', 'ar_internal_metadata')
        SQL
        connection.exec("TRUNCATE #{tables.join(', ')} RESTART IDENTITY CASCADE")
        [ 'base', *states ].each { |state| connection.exec(File.read(File.join(STATE_DIRECTORY, "#{state}.sql"))) }
      end
    rescue PG::Error => e
      # 메시지에는 접속 정보나 SQL 값이 들어갈 수 있다.
      ApiSnapshots.fail_snapshot!("database reset failed: #{e.class}")
    ensure
      connection&.close
    end

    def fetch(base_url, request)
      headers = request.fetch('headers').merge(auth_headers(base_url, request['auth']))
      send_request(base_url, request.fetch('method'), request.fetch('path'), headers, request['body'])
    rescue *NETWORK_ERRORS => e
      ApiSnapshots.fail_snapshot!("request failed: #{e.class}")
    end

    # fixture 사용자 john으로 로그인한다. session은 쿠키, bearer는 Authorization 헤더를 쓴다.
    def auth_headers(base_url, auth)
      return {} unless auth

      ApiSnapshots.fail_snapshot!("unsupported auth: #{auth}") unless %w[session bearer].include?(auth)
      body = JSON.generate(user: { email: 'john@example.com', password: 'password' }, session_only: auth == 'session')
      headers = { 'accept' => 'application/json', 'content-type' => 'application/json' }
      response = send_request(base_url, 'POST', '/api/v1/auth/login', headers, body)
      ApiSnapshots.fail_snapshot!("login failed: #{response.status}") unless response.status == 200

      if auth == 'bearer'
        { 'authorization' => response.headers.fetch('authorization') { ApiSnapshots.fail_snapshot!('login returned no token') } }
      else
        { 'cookie' => response.headers.fetch('set-cookie', []).map { |cookie| cookie.split(';', 2).first }.join('; ') }
      end
    end

    def send_request(base_url, method, path, headers, body)
      uri = URI.join(base_url, path)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https', open_timeout: 5, read_timeout: 30) do |http|
        http.send_request(method, uri.request_uri, body, headers)
      end
      # Set-Cookie는 합치면 쿠키 경계가 사라져 뒤쪽 값을 비밀로 알아보지 못한다.
      headers = response.to_hash.to_h { |key, values| [ key, key == 'set-cookie' ? values : values.join(', ') ] }
      Response.new(status: response.code.to_i, headers:, body: response.body.to_s.dup.force_encoding(Encoding::UTF_8))
    end
  end
end
