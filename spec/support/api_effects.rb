# typed: false
# frozen_string_literal: true

require 'json'
require_relative 'api_snapshots'

# 요청 하나가 남긴 DB 변경과 Job 등록을 기준 파일과 비교한다. Rails를 부팅하지 않는다.
module ApiEffects
  DIRECTORY = File.expand_path('../fixtures/api_effects', __dir__).freeze
  SECRET_COLUMN = /token|password|secret|digest|(?:private|public)_key|webhook_url|\A(?:auth|p256dh|endpoint)\z/i
  SENSITIVE_KEY = Regexp.union(ApiSnapshots::SECRET_KEY, SECRET_COLUMN)
  UUID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/
  # SecureRandom.urlsafe_base64(16).downcase를 FriendlyId의 parameterize로 다듬은 형식:
  # 소문자·숫자·`_`·`-` 최대 22자, 양끝 `-` 불가, 연속 `--` 불가.
  RANDOM_SLUG = /\A(?=.{1,22}\z)[a-z0-9_](?:[a-z0-9_]|-(?=[a-z0-9_]))*\z/
  WRITE_METHODS = %w[POST PUT PATCH DELETE].freeze
  # 인증·계정 API는 #1463에서 더한다.
  EXEMPT_PATH = %r{\A/api/v1/(?:auth|account)(?:/|\z)}

  class << self
    def exist?(name)
      File.file?(File.join(DIRECTORY, "#{name}.json"))
    end

    # 파일명이 아니라 실제 요청 JSON의 method·path와 스냅샷의 2xx 상태로 부수 효과 검증 대상을 판정한다.
    def required?(name, request: nil)
      request ||= ApiSnapshots.read_request!(name)
      return false unless WRITE_METHODS.include?(request['method'])
      return false if EXEMPT_PATH.match?(request['path'])

      snapshot_path = File.join(ApiSnapshots::DIRECTORY, "#{name}.json")
      return false unless File.file?(snapshot_path)

      parsed = JSON.parse(File.read(snapshot_path))
      status = parsed['status'] if parsed.is_a?(Hash)
      status.is_a?(Integer) && status.between?(200, 299)
    rescue JSON::ParserError, EncodingError
      ApiSnapshots.fail_snapshot!("invalid snapshot JSON: #{File.basename(snapshot_path)}")
    end

    # 앱 테이블 전체의 행. 바뀌지 않아야 할 테이블이 바뀐 것도 찾으려고 모두 읽는다.
    def capture(connection)
      ApiSnapshots.app_tables(connection).to_h do |table|
        rows = connection.exec("SELECT to_jsonb(t) FROM ra_news.#{table} t ORDER BY id").column_values(0)
        [ table, rows.map { |row| JSON.parse(row) } ]
      end
    end

    def diff(before, after, jobs, response: nil, redact: [])
      database = after.to_h { |table, rows| [ table, table_diff(before.fetch(table), rows) ] }.reject { |_, changes| changes.empty? }
      redact_inserted_post_slug!(database, response:, redact:) if post_slug_redacted?(redact)
      canonicalize({ 'database' => database, 'jobs' => jobs }, ApiSnapshots::JsonSerializer.new)
    end

    # ActiveJob이 직렬화한 Job에서 구현과 무관한 부분만 남긴다. 실행마다 바뀌는 job_id 등은 뺀다.
    def job_entry(job)
      { 'job' => job['job_class'], 'queue' => job['queue_name'], 'arguments' => job['arguments'], 'scheduled_at' => job['scheduled_at'] }
    end

    # 실패 메시지에는 값 대신 달라진 테이블 이름만 남긴다.
    def verify!(effects, name, update: false, directory: DIRECTORY)
      env = update ? ENV.to_h.merge('UPDATE_SNAPSHOTS' => 'true') : {}
      file = ApiSnapshots::SnapshotFile.new(directory, name, env)
      serializer = ApiSnapshots::JsonSerializer.new
      validate_effects!(effects)
      actual = canonicalize(effects, serializer)
      actual_json = serializer.dump(actual)
      file.write(actual_json)
      expected = canonicalize(JSON.parse(file.read), serializer)
      return if serializer.dump(expected) == actual_json

      ApiSnapshots.fail_snapshot!(
        "effects mismatch: #{name}.json (differs in: #{mismatched_parts(expected, actual, serializer).join(', ')})"
      )
    rescue JSON::GeneratorError, EncodingError
      ApiSnapshots.fail_snapshot!('invalid effects encoding or JSON')
    end

    private

    def table_diff(before, after)
      old = before.to_h { |row| [ row['id'], row ] }
      new = after.to_h { |row| [ row['id'], row ] }
      updated = (old.keys & new.keys).filter_map do |id|
        changes = row_changes(old[id], new[id])
        { 'id' => id, 'changes' => changes } if changes.any?
      end
      {
        'inserted' => new.except(*old.keys).values.map { |row| mask_row(row) },
        'updated' => updated,
        'deleted' => old.except(*new.keys).values.map { |row| mask_row(row) }
      }.reject { |_, rows| rows.empty? }
    end

    def row_changes(old, new)
      new.filter_map { |column, value| [ column, [ mask(column, old[column]), mask(column, value) ] ] if old[column] != value }.to_h
    end

    def mask_row(row) = row.to_h { |column, value| [ column, mask(column, value) ] }

    # 값은 가리되 null인지와 바뀌었는지는 남긴다.
    def mask(column, value)
      return value if value.nil?
      return '[REDACTED]' if SECRET_COLUMN.match?(column)

      value.is_a?(String) && UUID.match?(value) ? '[UUID]' : value
    end

    def post_slug_redacted?(redact)
      redact.include?(%w[post slug]) || redact.include?(%w[id])
    end

    # 무작위 slug를 [RANDOM]으로 바꾸기 전에, 응답의 slug와 실제 삽입된 posts 행의 slug 일치 및 생성 형식을 먼저 확인한다.
    def redact_inserted_post_slug!(database, response:, redact:)
      inserted = database.dig('posts', 'inserted')
      ApiSnapshots.fail_snapshot!('missing inserted post for redacted slug') if inserted.nil? || inserted.empty?

      body = parse_response_json(response)
      row, response_slug = find_inserted_post_and_slug(inserted, body, redact)
      unless row && response_slug.is_a?(String) && row['slug'] == response_slug
        ApiSnapshots.fail_snapshot!('post slug mismatch between response and database')
      end
      ApiSnapshots.fail_snapshot!('invalid random post slug') unless RANDOM_SLUG.match?(row['slug'])

      row['slug'] = '[RANDOM]'
    end

    def parse_response_json(response)
      raw = response&.body
      ApiSnapshots.fail_snapshot!('invalid response JSON for redacted post slug') unless raw.is_a?(String) && !raw.empty?

      parsed = JSON.parse(raw)
      ApiSnapshots.fail_snapshot!('invalid response JSON for redacted post slug') unless parsed.is_a?(Hash)

      parsed
    rescue JSON::ParserError
      ApiSnapshots.fail_snapshot!('invalid response JSON for redacted post slug')
    end

    def find_inserted_post_and_slug(inserted, body, redact)
      if redact.include?(%w[post slug])
        post_id = body.dig('post', 'id')
        [ inserted.find { |candidate| candidate['id'] == post_id }, body.dig('post', 'slug') ]
      else
        [ (inserted.first if inserted.one?), body['id'] ]
      end
    end

    # 객체 키를 먼저 정규화한 뒤 Job 배열을 정렬해, 구현별 키 순서나 등록 순서 차이를 없앤다.
    def canonicalize(effects, serializer)
      normalized = serializer.canonical(effects)
      jobs = normalized['jobs'].sort_by { |job| JSON.generate(job) }
      normalized.merge('jobs' => jobs)
    end

    def validate_effects!(effects)
      unless effects.is_a?(Hash) && effects['database'].is_a?(Hash) && effects['jobs'].is_a?(Array)
        ApiSnapshots.fail_snapshot!('invalid effects structure')
      end

      effects['database'].each do |table, changes|
        validate_safe_key!(table)
        validate_table_changes!(changes)
      end
      effects['jobs'].each { |job| validate_safe_value!(job) }
    end

    def validate_table_changes!(changes)
      ApiSnapshots.fail_snapshot!('invalid effects structure') unless changes.is_a?(Hash)

      changes.each do |kind, rows|
        ApiSnapshots.fail_snapshot!('invalid effects structure') unless rows.is_a?(Array)

        case kind
        when 'inserted', 'deleted' then rows.each { |row| validate_db_row!(row) }
        when 'updated' then rows.each { |entry| validate_db_update!(entry) }
        else ApiSnapshots.fail_snapshot!('invalid effects structure')
        end
      end
    end

    def validate_db_row!(row)
      ApiSnapshots.fail_snapshot!('invalid effects structure') unless row.is_a?(Hash)

      row.each do |column, value|
        validate_column_value!(column, value)
      end
    end

    def validate_db_update!(entry)
      unless entry.is_a?(Hash) && entry['changes'].is_a?(Hash)
        ApiSnapshots.fail_snapshot!('invalid effects structure')
      end

      validate_safe_value!(entry['id'])
      entry['changes'].each do |column, pair|
        ApiSnapshots.fail_snapshot!('invalid effects structure') unless pair.is_a?(Array) && pair.size == 2

        pair.each { |value| validate_column_value!(column, value) }
      end
    end

    def validate_column_value!(column, value)
      ApiSnapshots.fail_snapshot!('unsupported value in effects') unless column.is_a?(String)
      if SECRET_COLUMN.match?(column)
        return if value.nil? || value == '[REDACTED]'

        ApiSnapshots.fail_snapshot!('unexpected sensitive field in effects')
      end

      validate_safe_key!(column)
      validate_safe_value!(value)
    end

    def validate_safe_key!(key)
      ApiSnapshots.fail_snapshot!('unsupported value in effects') unless key.is_a?(String)
      return unless SENSITIVE_KEY.match?(key) || ApiSnapshots::SECRET_VALUE.match?(key)

      ApiSnapshots.fail_snapshot!('unexpected sensitive field in effects')
    end

    def validate_safe_value!(value)
      case value
      when Hash
        value.each do |key, child|
          validate_safe_key!(key)
          validate_safe_value!(child)
        end
      when Array
        value.each { |child| validate_safe_value!(child) }
      when String
        ApiSnapshots.fail_snapshot!('unexpected sensitive value in effects') if ApiSnapshots::SECRET_VALUE.match?(value)
      when Integer, TrueClass, FalseClass, NilClass
        nil
      when Float
        ApiSnapshots.fail_snapshot!('unsupported value in effects') unless value.finite?
      else
        ApiSnapshots.fail_snapshot!('unsupported value in effects')
      end
    end

    def mismatched_parts(expected, actual, serializer)
      tables = [ expected, actual ].map { |effects| effects.fetch('database', {}) }
      parts = tables.flat_map(&:keys).uniq.reject { |table| serializer.dump(tables[0][table]) == serializer.dump(tables[1][table]) }
      parts << 'jobs' unless serializer.dump(expected['jobs']) == serializer.dump(actual['jobs'])
      parts.sort
    end
  end
end
