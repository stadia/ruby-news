# typed: false
# frozen_string_literal: true

require 'json'
require 'fileutils'
# Use only the matcher's serializer + file protocol. The gem's FileOperator
# creates missing files in normal runs and accepts any UPDATE_SNAPSHOTS value.
require 'rspec/snapshot/matchers/match_snapshot'

module ApiSnapshots
  DIRECTORY = File.expand_path('../fixtures/api_snapshots', __dir__).freeze
  REQUEST_DIRECTORY = File.expand_path('../fixtures/api_requests', __dir__).freeze
  STATE_DIRECTORY = File.expand_path('../fixtures/api_states', __dir__).freeze
  REQUEST_KEYS = %w[method path headers].freeze
  OPTIONAL_REQUEST_KEYS = %w[body auth state redact].freeze
  ENVELOPE_PARTS = %w[status headers body_kind body].freeze
  HEADERS = %w[content-type cache-control retry-after].freeze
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
      "#{JSON.pretty_generate(sort_keys(value))}\n"
    end

    private

    def sort_keys(value)
      case value
      when Hash then value.sort.to_h.transform_values { |child| sort_keys(child) }
      when Array then value.map { |child| sort_keys(child) }
      else value
      end
    end
  end

  # Implements rspec-snapshot's file protocol with JSON filenames and
  # explicit write permission. No ENV changes or global matcher patches.
  class SnapshotFile
    attr_reader :snapshot_path

    def initialize(directory, name, env)
      unless name.match?(/\A(?:get|post|patch|put|delete|head)_api_v1_[a-z0-9_]+\z/)
        ApiSnapshots.fail_snapshot!('invalid snapshot name')
      end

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

    # 앱 테이블을 비우고 상태 SQL을 넣는다. 트랜잭션은 호출하는 쪽이 연다.
    def load_state!(connection, states)
      tables = connection.exec(<<~SQL).column_values(0)
        SELECT quote_ident(tablename) FROM pg_tables
        WHERE schemaname = 'ra_news' AND tablename NOT IN ('schema_migrations', 'ar_internal_metadata')
      SQL
      connection.exec("TRUNCATE #{tables.join(', ')} RESTART IDENTITY CASCADE")
      [ 'base', *states ].each { |state| connection.exec(File.read(File.join(STATE_DIRECTORY, "#{state}.sql"))) }
    end

    def request_path(name)
      File.join(REQUEST_DIRECTORY, "#{name}.json")
    end

    def read_request!(name)
      fail_snapshot!("missing request: #{name}.json") unless File.file?(request_path(name))

      request = JSON.parse(File.read(request_path(name)))
      unsupported = request.keys - REQUEST_KEYS - OPTIONAL_REQUEST_KEYS
      fail_snapshot!("unsupported request keys: #{unsupported.join(', ')}") if unsupported.any?
      missing = REQUEST_KEYS - request.keys
      fail_snapshot!("missing request keys: #{missing.join(', ')}") if missing.any?
      request
    rescue JSON::ParserError
      fail_snapshot!("invalid request JSON: #{name}.json")
    end

    def fail_snapshot!(message)
      raise RSpec::Expectations::ExpectationNotMetError, message, cause: nil
    end

    private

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

      secrets = response_secrets(response, value, redact)
      { 'status' => response.status, 'headers' => sanitize(headers, [], [], secrets),
        'body_kind' => kind, 'body' => sanitize(value, [], redact, secrets) }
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

    # 검증 오류의 fields.password 등은 비밀 값이 아니라 속성별 오류 문구다.
    def error_messages?(path, value)
      path == [ 'fields' ] && value.is_a?(Array) && value.all?(String)
    end

    def sanitize(value, path, redact, secrets)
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
          if sensitive_value?(key, secrets) || (SECRET_KEY.match?(key) && !redact.include?(child_path) && !error_messages?(path, child))
            fail_snapshot!('unexpected sensitive field in snapshot')
          end
          [ key, sanitize(child, child_path, redact, secrets) ]
        end
      when Array
        value.map.with_index { |child, index| sanitize(child, path + [ index ], redact, secrets) }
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
    expect_same_request(response, name) if File.file?(ApiSnapshots.request_path(name))
    ApiSnapshots.verify!(response, name, **options)
  end

  # HTTP 비교 도구가 보낼 요청 파일이 이 spec의 실제 요청과 어긋나지 않게 한다.
  def expect_same_request(response, name)
    expected = ApiSnapshots.read_request!(name)
    actual = response.request
    same = actual.request_method == expected['method'] && actual.original_fullpath == expected['path'] &&
      expected['headers'].all? { |key, value| actual.headers[key] == value } &&
      actual.raw_post.to_s.b == expected['body'].to_s.b &&
      actual.headers['authorization'].present? == (expected['auth'] == 'bearer')
    ApiSnapshots.fail_snapshot!("request mismatch: #{name}.json") unless same
  end

  # HTTP 비교와 같은 상태를 테스트 트랜잭션에 넣는다. SQL의 id가 fixture와 같아 articles(:ruby_article) 등을 그대로 쓴다.
  # fixture 접근자가 이전 값을 캐시하지 않도록 예제에서 가장 먼저 부른다.
  def load_api_state(name)
    states = ApiSnapshots.read_request!(name).fetch('state', [])
    ApiSnapshots.load_state!(ActiveRecord::Base.connection.raw_connection, states)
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
