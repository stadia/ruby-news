# typed: false
# frozen_string_literal: true

require 'ipaddr'
require 'net/http'
require 'pg'
require 'rspec/expectations'
require_relative 'api_effects'
require_relative 'api_parity_upstream'
require_relative 'api_snapshots'

# 요청 파일을 로컬 테스트 서버(base URL)에 보내고 응답을 API 스냅샷과 비교한다. Rails를 부팅하지 않는다.
# 비교·민감정보 규칙은 RSpec과 갈라지지 않도록 ApiSnapshots.verify!에 맡긴다.
module ApiParity
  Response = Data.define(:status, :headers, :body)
  LOCAL_HOSTS = %w[localhost 127.0.0.1 ::1].freeze
  PARITY_DB_SUFFIX = '_parity_test'
  PARITY_LOCK_KEY = 1_444_001_451
  NETWORK_ERRORS = [
    SystemCallError, SocketError, IOError, Timeout::Error, OpenSSL::SSL::SSLError,
    Net::ProtocolError, Net::HTTPBadResponse, Net::HTTPHeaderSyntaxError
  ].freeze

  class << self
    def parse_base_url(url)
      return nil unless url.is_a?(String) && url.match?(%r{\Ahttps?://[^/\s]+/?\z})

      uri = URI.parse(url)
      return nil unless uri.is_a?(URI::HTTP) && uri.userinfo.nil?
      return nil unless LOCAL_HOSTS.include?(uri.hostname)
      return nil unless (uri.path.empty? || uri.path == '/') && uri.query.nil? && uri.fragment.nil?
      return nil unless uri.port.is_a?(Integer) && uri.port.between?(1, 65_535)

      uri
    rescue URI::InvalidURIError
      nil
    end

    def valid_database_url?(url)
      return false unless url.is_a?(String) && !url.empty?

      uri = URI.parse(url)
      db_name = uri.path.to_s.delete_prefix('/')
      %w[postgres postgresql].include?(uri.scheme) &&
        LOCAL_HOSTS.include?(uri.hostname) &&
        !db_name.include?('/') &&
        db_name.end_with?(PARITY_DB_SUFFIX)
    rescue URI::InvalidURIError
      false
    end

    # database_url이 있으면 parity 전용 DB를 잠그고 시나리오마다 비운 뒤 상태 SQL을 넣는다.
    # update_effects는 이름을 준 시나리오의 부수 효과 기준 파일을 새로 쓴다.
    def run(base_url, names, database_url: nil, update_effects: false, out: $stdout)
      base_uri = parse_base_url(base_url)
      unless base_uri
        out.puts 'FAIL: invalid base URL'
        return false
      end

      ApiSnapshots.fail_snapshot!('updating effects needs a parity database and scenario names') if update_effects && (names.empty? || !database_url)

      with_database_lock(database_url) do |connection|
        names = scenario_names if names.empty?
        results = names.map { |name| run_scenario(base_uri, name, connection, update_effects, out) }
        results.any? && results.all?
      end
    rescue RSpec::Expectations::ExpectationNotMetError => e
      out.puts "FAIL: #{e.message}"
      false
    end

    private

    def run_scenario(base_uri, name, connection, update_effects, out)
      label = ApiSnapshots.valid_name?(name) ? name : '<invalid>'
      request = ApiSnapshots.read_request!(name)
      uri = resolve_uri(base_uri, request.fetch('path'))
      sql_files = ApiSnapshots.state_files!(request.fetch('state', []), name) if connection
      reset_database!(connection, sql_files) if connection
      auth = with_network_errors { auth_headers(base_uri, request['auth']) }
      before = effects_baseline(connection) if connection && (update_effects || ApiEffects.required?(name, request:) || ApiEffects.exist?(name))
      response = with_network_errors { send_request(uri, request.fetch('method'), request.fetch('headers').merge(auth), request['body']) }
      ApiSnapshots.verify_response_headers!(response, request.fetch('expect_headers', {}), name)
      redact = request.fetch('redact', [])
      # env를 비워 UPDATE_SNAPSHOTS가 있어도 기준 파일을 덮어쓰지 않는다.
      ApiSnapshots.verify!(response, name, env: {}, redact:)
      verify_effects!(connection, name, before, update_effects, response:, redact:, authorization: auth['authorization']) if before
      out.puts "PASS #{label}"
      true
    rescue RSpec::Expectations::ExpectationNotMetError => e
      out.puts "FAIL #{label}: #{e.message}"
      false
    end

    def scenario_names
      Dir.children(ApiSnapshots::REQUEST_DIRECTORY).filter_map { |file| file.delete_suffix!('.json') }.sort
    end

    def with_database_lock(url)
      return yield(nil) unless url

      ApiSnapshots.fail_snapshot!('refusing to reset a non-parity database') unless valid_database_url?(url)
      connection = connect_parity_database!(url)
      acquire_advisory_lock!(connection)
      yield(connection)
    rescue PG::Error => e
      # 메시지에는 접속 정보나 SQL 값이 들어갈 수 있다.
      ApiSnapshots.fail_snapshot!("database reset failed: #{e.class}")
    ensure
      connection&.close
    end

    def connect_parity_database!(url)
      connection = PG.connect(url)
      verify_parity_connection!(connection)
      connection
    rescue StandardError
      connection&.close
      raise
    end

    def verify_parity_connection!(connection)
      # URL 문자열뿐 아니라 실제 연결된 DB명·호스트·해석된 루프백 IP를 함께 검증한다.
      db_ok = connection.db.to_s.end_with?(PARITY_DB_SUFFIX)
      host_ok = LOCAL_HOSTS.include?(connection.host) && loopback_address?(connection.hostaddr)
      return if db_ok && host_ok

      ApiSnapshots.fail_snapshot!('refusing to reset a non-parity database')
    end

    def loopback_address?(address)
      return false unless address.is_a?(String) && !address.empty?

      IPAddr.new(address).loopback?
    rescue IPAddr::InvalidAddressError
      false
    end

    def acquire_advisory_lock!(connection)
      locked = connection.exec_params('SELECT pg_try_advisory_lock($1)', [ PARITY_LOCK_KEY ]).getvalue(0, 0)
      return if locked == 't'

      ApiSnapshots.fail_snapshot!('parity database is locked by another run')
    end

    def reset_database!(connection, sql_files)
      verify_parity_connection!(connection)
      connection.exec('SET client_min_messages = error; SET search_path = ra_news, public')
      connection.transaction { ApiSnapshots.load_state!(connection, sql_files) }
    rescue PG::Error => e
      ApiSnapshots.fail_snapshot!("database reset failed: #{e.class}")
    end

    def resolve_uri(base_uri, path)
      uri = URI.join(base_uri, path)
      same_origin = uri.scheme == base_uri.scheme && uri.host == base_uri.host && uri.port == base_uri.port
      ApiSnapshots.fail_snapshot!('request origin mismatch') unless same_origin && uri.path.start_with?('/api/v1/')
      uri
    rescue URI::InvalidURIError
      ApiSnapshots.fail_snapshot!('invalid request path')
    end

    # 로그인이 남긴 DB 변경과 Job·메일은 요청의 부수 효과가 아니므로 로그인 뒤를 기준으로 삼는다.
    def effects_baseline(connection)
      ApiParityUpstream.take_jobs
      ApiParityUpstream.take_mails
      ApiEffects.capture(connection)
    end

    def verify_effects!(connection, name, before, update, response:, redact:, authorization:)
      effects = ApiEffects.diff(
        before, ApiEffects.capture(connection), ApiParityUpstream.take_jobs,
        mails: ApiParityUpstream.take_mails, response:, redact:, authorization:
      )
      ApiEffects.verify!(effects, name, update:)
    end

    def with_network_errors
      yield
    rescue *NETWORK_ERRORS, ArgumentError => e
      ApiSnapshots.fail_snapshot!("request failed: #{e.class}")
    end

    # fixture 사용자 john으로 로그인한다. session은 쿠키, bearer는 Authorization 헤더를 쓴다.
    def auth_headers(base_uri, auth)
      return {} unless auth

      body = JSON.generate(user: { email: 'john@example.com', password: 'password' }, session_only: auth == 'session')
      headers = { 'accept' => 'application/json', 'content-type' => 'application/json' }
      login_uri = resolve_uri(base_uri, '/api/v1/auth/login')
      response = send_request(login_uri, 'POST', headers, body)
      ApiSnapshots.fail_snapshot!("login failed: #{response.status}") unless response.status == 200

      extract_auth_header(response, auth)
    end

    def extract_auth_header(response, auth)
      if auth == 'bearer'
        token = response.headers['authorization'].to_s
        ApiSnapshots.fail_snapshot!('login returned no token') unless token.match?(/\ABearer \S+\z/)
        { 'authorization' => token }
      else
        pairs = session_cookie_pairs(response.headers.fetch('set-cookie', []))
        ApiSnapshots.fail_snapshot!('login returned no session cookie') if pairs.empty?
        { 'cookie' => pairs.join('; ') }
      end
    end

    def session_cookie_pairs(cookies)
      Array(cookies).filter_map do |cookie|
        pair = cookie.to_s.split(';', 2).first.to_s.strip
        _name, value = pair.split('=', 2)
        pair if value && !value.empty?
      end
    end

    def send_request(uri, method, headers, body)
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == 'https', open_timeout: 5, read_timeout: 30) do |http|
        http.send_request(method, uri.request_uri, body, headers)
      end
      # Set-Cookie는 합치면 쿠키 경계가 사라져 뒤쪽 값을 비밀로 알아보지 못한다.
      headers = response.to_hash.to_h { |key, values| [ key, key == 'set-cookie' ? values : values.join(', ') ] }
      Response.new(status: response.code.to_i, headers:, body: response.body.to_s.dup.force_encoding(Encoding::UTF_8))
    end
  end
end
