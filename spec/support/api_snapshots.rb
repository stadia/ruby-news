# typed: false
# frozen_string_literal: true

require 'ipaddr'
require 'json'
require 'fileutils'
# Use only the matcher's serializer + file protocol. The gem's FileOperator
# creates missing files in normal runs and accepts any UPDATE_SNAPSHOTS value.
require 'rspec/snapshot/matchers/match_snapshot'

module ApiSnapshots
  DIRECTORY = File.expand_path('../fixtures/api_snapshots', __dir__).freeze
  REQUEST_DIRECTORY = File.expand_path('../fixtures/api_requests', __dir__).freeze
  STATE_DIRECTORY = File.expand_path('../fixtures/api_states', __dir__).freeze
  LOCAL_HOSTS = %w[localhost 127.0.0.1 ::1].freeze
  NAME_PATTERN = /\A(?:get|post|patch|put|delete|head)_api_v1_[a-z0-9_]+\z/
  STATE_NAME_PATTERN = /\A[a-z0-9_]+\z/
  REQUEST_KEYS = %w[method path headers].freeze
  OPTIONAL_REQUEST_KEYS = %w[body auth state redact expect_headers].freeze
  ALLOWED_REQUEST_METHODS = %w[GET HEAD POST PATCH PUT DELETE].freeze
  ALLOWED_AUTH_MODES = %w[session bearer].freeze
  ALLOWED_HEADER_ASSERTIONS = %w[present absent bearer].freeze
  REQUEST_HEADERS = %w[accept content-type accept-language].freeze
  TEST_CLIENT_DEFAULT_ACCEPT = 'text/xml,application/xml,application/xhtml+xml,text/html;q=0.9,text/plain;q=0.8,image/png,*/*;q=0.5'
  ENVELOPE_PARTS = %w[status headers body_kind body].freeze
  HEADERS = %w[content-type cache-control retry-after].freeze
  VALIDATION_ERROR_KEYS = %w[password password_confirmation current_password reset_password_token].freeze
  VALIDATION_ERROR_MESSAGES = [
    '올바르지 않은 값입니다',
    '이 일치하지 않습니다',
    '을 입력해 주세요',
    '내용을 입력해 주세요'
  ].freeze
  SECRET_KEY = /token|password|csrf|secret|authorization|cookie|signature|credential|api.?key/i
  SECRET_VALUE = %r{
    \bBearer\s+\S+ |
    \beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+ |
    /rails/active_storage/ |
    discord(?:app)?\.com/api(?:/v\d+)?/webhooks/ |
    hooks\.slack\.com/services/ |
    [?&](?:[^=&\s]*(?:signature|token|credential|secret|password|api.?key)|sig|key)= |
    https?://[^/\s]+@
  }ix

  class JsonSerializer
    def dump(value)
      "#{JSON.pretty_generate(canonical(value))}\n"
    end

    def canonical(value)
      case value
      when Hash then value.sort.to_h.transform_values { |child| canonical(child) }
      when Array then value.map { |child| canonical(child) }
      else value
      end
    end
  end

  # Implements rspec-snapshot's file protocol with JSON filenames and
  # explicit write permission. No ENV changes or global matcher patches.
  class SnapshotFile
    attr_reader :snapshot_path

    def initialize(directory, name, env)
      ApiSnapshots.validate_name!(name)

      @snapshot_path = File.join(directory, "#{name}.json")
      @update = env['UPDATE_SNAPSHOTS'] == 'true'
      if @update && (env.key?('CI') || env.key?('GITHUB_ACTIONS'))
        ApiSnapshots.fail_snapshot!('snapshot updates are disabled in CI')
      end
    end

    def write(value)
      return unless @update

      FileUtils.mkdir_p(File.dirname(snapshot_path))
      File.write(snapshot_path, value)
    end

    def read
      unless File.file?(snapshot_path)
        ApiSnapshots.fail_snapshot!("missing snapshot: #{File.basename(snapshot_path)} (run explicit local update)")
      end

      JsonSerializer.new.dump(JSON.parse(File.read(snapshot_path)))
    rescue JSON::ParserError, EncodingError
      ApiSnapshots.fail_snapshot!("invalid snapshot JSON: #{File.basename(snapshot_path)}")
    end
  end

  class << self
    def verify!(response, name, directory: DIRECTORY, env: ENV, redact: [])
      file = SnapshotFile.new(directory, name, env)
      actual = envelope(response, redact:)
      serializer = JsonSerializer.new
      matcher = RSpec::Snapshot::Matchers::MatchSnapshot.new(serializer, file)

      # Do not let RSpec format either operand: an old/edited snapshot or an
      # unexpected response might contain a secret. Review a local file diff
      # only after the sanitized explicit update.
      fail_snapshot!(mismatch_message(name, file, actual, serializer)) unless matcher.matches?(actual)
    rescue JSON::GeneratorError, EncodingError
      fail_snapshot!('invalid snapshot response encoding or JSON')
    end

    def app_tables(connection)
      connection.exec(<<~SQL).column_values(0)
        SELECT quote_ident(tablename) FROM pg_tables
        WHERE schemaname = 'ra_news' AND tablename NOT IN ('schema_migrations', 'ar_internal_metadata')
        ORDER BY tablename
      SQL
    end

    # 앱 테이블을 비우고 상태 SQL을 넣는다. 트랜잭션은 호출하는 쪽이 연다.
    def load_state!(connection, sql_files)
      connection.exec("TRUNCATE #{app_tables(connection).join(', ')} RESTART IDENTITY CASCADE")
      sql_files.each { |path| connection.exec(File.read(path)) }
    end

    def verify_test_transaction!(ar_connection, raw_connection)
      in_test = defined?(Rails) && Rails.env.test?
      in_transaction = ar_connection.open_transactions.positive? &&
        defined?(PG::Constants::PQTRANS_INTRANS) && raw_connection.transaction_status == PG::Constants::PQTRANS_INTRANS
      local_test_db = raw_connection.db.to_s.end_with?('_test') &&
        LOCAL_HOSTS.include?(raw_connection.host) &&
        loopback_address?(raw_connection.hostaddr)
      return if in_test && in_transaction && local_test_db

      fail_snapshot!('refusing to load API state outside a local test transaction')
    end

    def loopback_address?(address)
      return false unless address.is_a?(String) && !address.empty?

      IPAddr.new(address).loopback?
    rescue IPAddr::InvalidAddressError
      false
    end

    def state_files!(states, name)
      [ 'base', *states ].map do |state|
        path = File.join(STATE_DIRECTORY, "#{state}.sql")
        fail_snapshot!("missing state file: #{name}.json") unless File.file?(path)
        path
      end
    end

    def valid_name?(name)
      name.is_a?(String) && name.match?(NAME_PATTERN)
    end

    def validate_name!(name)
      fail_snapshot!('invalid snapshot name') unless valid_name?(name)
    end

    def request_path(name)
      validate_name!(name)
      File.join(REQUEST_DIRECTORY, "#{name}.json")
    end

    def read_request!(name)
      path = request_path(name)
      fail_snapshot!("missing request: #{name}.json") unless File.file?(path)

      request = JSON.parse(File.read(path))
      validate_request!(request, name)
      request
    rescue JSON::ParserError, EncodingError
      fail_snapshot!("invalid request JSON: #{name}.json")
    end

    def verify_response_headers!(response, assertions, name)
      return if assertions.empty?

      normalized = normalized_response_headers(response.headers)
      assertions.each do |header, rule|
        value = normalized[header.downcase]
        next if header_matches_rule?(header.downcase, value, rule)

        fail_snapshot!("response header contract mismatch: #{name}.json (#{header.downcase})")
      end
    end

    def fail_snapshot!(message)
      raise RSpec::Expectations::ExpectationNotMetError, message, cause: nil
    end

    private

    def validate_request!(request, name)
      fail_snapshot!("invalid request structure: #{name}.json") unless request.is_a?(Hash)
      fail_snapshot!("unsupported request keys: #{name}.json") if (request.keys - REQUEST_KEYS - OPTIONAL_REQUEST_KEYS).any?
      fail_snapshot!("missing request keys: #{name}.json") if (REQUEST_KEYS - request.keys).any?
      fail_snapshot!("unsupported request method: #{name}.json") unless ALLOWED_REQUEST_METHODS.include?(request['method'])
      fail_snapshot!("invalid request path: #{name}.json") unless valid_request_path?(request['path'])
      fail_snapshot!("invalid request headers: #{name}.json") unless valid_request_headers?(request['headers'])
      validate_optional_request_fields!(request, name)
    end

    def validate_optional_request_fields!(request, name)
      fail_snapshot!("invalid request body: #{name}.json") if request.key?('body') && !request['body'].is_a?(String)
      fail_snapshot!("unsupported request auth: #{name}.json") if request.key?('auth') && !ALLOWED_AUTH_MODES.include?(request['auth'])
      fail_snapshot!("invalid request state: #{name}.json") if request.key?('state') && !valid_request_states?(request['state'])
      fail_snapshot!("invalid request redact: #{name}.json") if request.key?('redact') && !valid_request_redact?(request['redact'])
      return unless request.key?('expect_headers') && !valid_expect_headers?(request['expect_headers'])

      fail_snapshot!("invalid request expect_headers: #{name}.json")
    end

    def valid_request_path?(path)
      path.is_a?(String) && path.start_with?('/api/v1/') && !path.match?(/[\r\n\s]/)
    end

    def valid_request_headers?(headers)
      return false unless headers.is_a?(Hash)

      headers.all? do |key, value|
        key.is_a?(String) && !key.empty? && value.is_a?(String) && !key.match?(/[\r\n]/) && !value.match?(/[\r\n]/)
      end
    end

    def valid_request_states?(states)
      states.is_a?(Array) && states.all? { |state| state.is_a?(String) && state.match?(STATE_NAME_PATTERN) }
    end

    def valid_request_redact?(redact)
      redact.is_a?(Array) && redact.all? do |path|
        path.is_a?(Array) && path.any? && path.all? { |part| part.is_a?(String) || part.is_a?(Integer) }
      end
    end

    def valid_expect_headers?(expect_headers)
      return false unless expect_headers.is_a?(Hash)

      expect_headers.all? do |key, rule|
        key.is_a?(String) && !key.empty? && !key.match?(/[\r\n]/) && ALLOWED_HEADER_ASSERTIONS.include?(rule)
      end
    end

    def normalized_response_headers(headers)
      headers.each_pair.each_with_object({}) { |(key, value), out| out[key.downcase] = value }
    end

    def header_matches_rule?(header, value, rule)
      case rule
      when 'absent' then value.nil? || (value.respond_to?(:empty?) && value.empty?)
      when 'present' then header == 'set-cookie' ? cookie_secrets(value).any? : !value.to_s.strip.empty?
      when 'bearer' then value.to_s.match?(/\ABearer \S+\z/)
      else false
      end
    end

    def envelope(response, redact:)
      headers = response.headers.each_pair.filter_map do |key, value|
        normalized = key.downcase
        [ normalized, value ] if HEADERS.include?(normalized)
      end.to_h
      body = response.body
      kind, value = if body.empty?
        [ 'empty', nil ]
      elsif headers.fetch('content-type', '').match?(%r{\Aapplication/(?:json|[^;]+\+json)(?:;|\z)}i)
        [ 'json', JSON.parse(body) ]
      else
        [ 'text', body ]
      end

      verify_redacted_post_permalink!(value, redact) if kind == 'json'
      validation_error = validation_failed_response?(response.status, value)
      secrets = response_secrets(response, value, redact)
      { 'status' => response.status, 'headers' => sanitize(headers, [], [], secrets),
        'body_kind' => kind, 'body' => sanitize(value, [], redact, secrets, validation_error:) }
    rescue JSON::ParserError, EncodingError
      fail_snapshot!('invalid snapshot response encoding or JSON')
    end

    def mismatch_message(name, file, actual, serializer)
      expected = JSON.parse(file.read)
      parts = if expected.is_a?(Hash)
        diff_parts = ENVELOPE_PARTS.select do |part|
          !expected.key?(part) || serializer.dump(expected[part]) != serializer.dump(actual[part])
        end
        diff_parts.empty? && expected.keys.sort != ENVELOPE_PARTS.sort ? [ 'envelope' ] : diff_parts
      else
        [ 'envelope' ]
      end
      suffix = parts.empty? ? '' : " (differs in: #{parts.join(', ')})"
      "snapshot mismatch: #{name}.json#{suffix}"
    end

    def response_secrets(response, body, redact)
      # Detect known secrets echoed elsewhere under an innocent-looking field.
      (redacted_secrets(body, redact) + header_secrets(response.headers)).uniq
    end

    def redacted_secrets(body, redact)
      redact.filter_map do |path|
        value = path.reduce(body) { |parent, key| parent.is_a?(Hash) || parent.is_a?(Array) ? parent[key] : nil }
        value if value.is_a?(String) && !value.empty?
      end
    end

    def header_secrets(headers)
      headers.each_pair.flat_map do |key, value|
        case key.downcase
        when 'authorization' then authorization_secrets(value)
        when 'set-cookie' then cookie_secrets(value)
        else []
        end
      end
    end

    def authorization_secrets(value)
      raw = value.to_s.strip
      token = raw.split(/\s+/, 2).last.to_s.strip
      [ raw, token ].reject(&:empty?).uniq
    end

    def cookie_secrets(value)
      Array(value).flat_map { |cookie| cookie.to_s.split("\n") }.filter_map do |line|
        pair = line.split(';', 2).first.to_s
        token = (pair.include?('=') ? pair.split('=', 2).last : pair).to_s.strip
        token unless token.empty?
      end
    end

    def sensitive_value?(value, secrets)
      SECRET_VALUE.match?(value) || secrets.any? { |secret| value.include?(secret) }
    end

    # 무작위 slug·permalink를 함께 치환할 때 치환 전에 형식과 두 필드의 일치를 먼저 확인한다.
    def verify_redacted_post_permalink!(body, redact)
      return unless redact.include?(%w[post slug]) && redact.include?(%w[post permalink])

      slug = body.is_a?(Hash) ? body.dig('post', 'slug') : nil
      permalink = body.is_a?(Hash) ? body.dig('post', 'permalink') : nil
      valid = slug.is_a?(String) && slug.match?(/\A[A-Za-z0-9_-]+\z/) && permalink == "/posts/#{slug}"
      fail_snapshot!('unexpected post permalink for redacted slug') unless valid
    end

    def validation_failed_response?(status, body)
      status == 422 &&
        body.is_a?(Hash) &&
        body.keys.sort == %w[error fields messages] &&
        body['error'] == 'validation_failed' &&
        body['messages'].is_a?(Array) &&
        body['messages'].all?(String)
    end

    # 422 validation_failed 응답의 허용된 fields 키 아래 공개 오류 문구만 민감 필드 키 검사에서 예외로 둔다.
    def error_messages?(path, key, value, validation_error)
      validation_error &&
        path == [ 'fields' ] &&
        VALIDATION_ERROR_KEYS.include?(key) &&
        value.is_a?(Array) &&
        value.any? &&
        value.all? { |message| VALIDATION_ERROR_MESSAGES.include?(message) }
    end

    def sanitize(value, path, redact, secrets, validation_error: false)
      if redact.include?(path) && !value.nil?
        unless value.is_a?(String) && !value.empty?
          fail_snapshot!('unexpected redacted field type or empty value')
        end
        return '[REDACTED]'
      end

      case value
      when Hash
        value.to_h do |key, child|
          child_path = path + [ key ]
          if sensitive_value?(key, secrets) ||
             (SECRET_KEY.match?(key) && !redact.include?(child_path) && !error_messages?(path, key, child, validation_error))
            fail_snapshot!('unexpected sensitive field in snapshot')
          end
          [ key, sanitize(child, child_path, redact, secrets, validation_error:) ]
        end
      when Array
        value.map.with_index { |child, index| sanitize(child, path + [ index ], redact, secrets, validation_error:) }
      when String
        fail_snapshot!('unexpected sensitive value in snapshot') if sensitive_value?(value, secrets)
        value
      else
        value
      end
    end
  end

  # Explicit opt-in at the end of existing Request Spec assertions.
  def expect_api_snapshot(response, name, **options)
    if File.file?(ApiSnapshots.request_path(name))
      expected = ApiSnapshots.read_request!(name)
      expect_same_request(response, name, expected:)
      ApiSnapshots.verify_response_headers!(response, expected.fetch('expect_headers', {}), name)
    end
    ApiSnapshots.verify!(response, name, **options)
  end

  # 별도 세션으로 Bearer 토큰만 발급해 대상 요청에 로그인 세션 쿠키가 남지 않게 한다.
  def auth_token(user)
    session = open_session
    session.post api_v1_auth_login_path, params: { user: { email: user.email, password: 'password' } }, as: :json
    session.response.headers.fetch('Authorization')
  end

  # HTTP 비교 도구가 보낼 요청 파일이 이 spec의 실제 요청과 어긋나지 않게 한다.
  def expect_same_request(response, name, expected: ApiSnapshots.read_request!(name))
    actual = response.request
    expected_headers = expected.fetch('headers').transform_keys(&:downcase)
    keys = ApiSnapshots::REQUEST_HEADERS | expected_headers.keys
    actual_headers = extract_request_headers(actual.headers, keys, expected_headers:, raw_post: actual.raw_post.to_s)
    same = actual.request_method == expected['method'] && actual.original_fullpath == expected['path'] &&
      actual_headers == expected_headers &&
      actual.raw_post.to_s.b == expected['body'].to_s.b &&
      same_auth_request?(actual, expected['auth'])
    ApiSnapshots.fail_snapshot!("request mismatch: #{name}.json") unless same
  end

  def same_auth_request?(actual, expected_auth)
    has_bearer = actual.headers['authorization'].present?
    has_cookie = actual.headers['cookie'].present?
    case expected_auth
    when 'bearer' then has_bearer && !has_cookie
    when 'session' then !has_bearer
    else !has_bearer && !has_cookie
    end
  end

  # HTTP 비교와 같은 상태를 테스트 트랜잭션에 넣는다. SQL의 id가 fixture와 같아 articles(:ruby_article) 등을 그대로 쓴다.
  # fixture 접근자가 이전 값을 캐시하지 않도록 예제에서 가장 먼저 부른다.
  def load_api_state(name)
    ar_connection = ActiveRecord::Base.connection
    raw_connection = ar_connection.raw_connection
    ApiSnapshots.verify_test_transaction!(ar_connection, raw_connection)
    states = ApiSnapshots.read_request!(name).fetch('state', [])
    ApiSnapshots.load_state!(raw_connection, ApiSnapshots.state_files!(states, name))
    # raw 연결로 넣은 SQL은 쿼리 캐시를 비우지 않아, 앞선 요청의 조회 결과가 남는다.
    ar_connection.clear_query_cache
  end

  def extract_request_headers(headers, keys, expected_headers:, raw_post:)
    source = headers.is_a?(Hash) ? headers.transform_keys(&:downcase) : headers
    keys.each_with_object({}) do |key, found|
      value = source[key]
      next if value.nil? || value.empty?
      next if test_client_default_header?(key, value, expected_headers:, raw_post:)

      found[key] = value
    end
  end

  def test_client_default_header?(key, value, expected_headers:, raw_post:)
    return false if expected_headers.key?(key)

    (key == 'accept' && value == ApiSnapshots::TEST_CLIENT_DEFAULT_ACCEPT) ||
      (key == 'content-type' && raw_post.empty? && value == 'application/x-www-form-urlencoded')
  end

  # Fix fixture values in the transaction, not in shared fixture YAML:
  # fixture ERB and automatic timestamps may have been cached before travel_to.
  def fix_snapshot_article_times
    fixed = Time.zone.parse('2026-11-29 12:00:00')
    articles(:ruby_article).update_columns(created_at: fixed - 1.hour, updated_at: fixed - 1.hour, published_at: fixed - 2.days)
    articles(:korean_content_article).update_columns(created_at: fixed - 2.hours, updated_at: fixed - 2.hours, published_at: fixed - 3.days)
    articles(:youtube_ruby_talk).update_columns(created_at: fixed - 3.hours, updated_at: fixed - 3.hours, published_at: fixed - 7.days)
  end

  def fix_snapshot_user_times(user)
    fixed = Time.zone.parse('2026-11-29 12:00:00')
    user.update_columns(created_at: fixed, updated_at: fixed, confirmed_at: fixed)
  end
end
