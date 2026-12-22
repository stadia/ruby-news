# typed: false
# frozen_string_literal: true

require 'json'
require 'fileutils'
# Use only the matcher's serializer + file protocol. The gem's FileOperator
# creates missing files in normal runs and accepts any UPDATE_SNAPSHOTS value.
require 'rspec/snapshot/matchers/match_snapshot'

module ApiSnapshots
  DIRECTORY = File.expand_path('../fixtures/api_snapshots', __dir__).freeze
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
      matcher = RSpec::Snapshot::Matchers::MatchSnapshot.new(JsonSerializer.new, file)

      # Do not let RSpec format either operand: an old/edited snapshot or an
      # unexpected response might contain a secret. Review a local file diff
      # only after the sanitized explicit update.
      fail_snapshot!("snapshot mismatch: #{name}.json") unless matcher.matches?(actual)
    rescue JSON::GeneratorError, EncodingError
      fail_snapshot!('invalid snapshot response encoding or JSON')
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

    def response_secrets(response, body, redact)
      # Detect known secrets echoed elsewhere under an innocent-looking field.
      secrets = redact.filter_map do |path|
        value = path.reduce(body) { |parent, key| parent.is_a?(Hash) || parent.is_a?(Array) ? parent[key] : nil }
        value if value.is_a?(String) && !value.empty?
      end
      response.headers.each_pair do |key, value|
        case key.downcase
        when 'authorization'
          token = value.to_s.split(' ', 2).last
          secrets << token if token && !token.empty?
        when 'set-cookie'
          Array(value).each do |cookie|
            cookie.to_s.split("\n").each do |line|
              cookie_name, token = line.split(';', 2).first.to_s.split('=', 2)
              if cookie_name.match?(/session|token|csrf|auth|remember/i) && token && !token.empty?
                secrets << token
              end
            end
          end
        end
      end
      secrets
    end

    def sensitive_value?(value, secrets)
      SECRET_VALUE.match?(value) || secrets.any? { |secret| value.include?(secret) }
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
          if sensitive_value?(key, secrets) || (SECRET_KEY.match?(key) && !redact.include?(child_path))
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
    ApiSnapshots.verify!(response, name, **options)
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
