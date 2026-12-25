# typed: false
# frozen_string_literal: true

require 'digest'
require 'json'
require_relative 'api_snapshots'

# 요청 하나가 남긴 DB 변경·Job 등록·메일 발송을 기준 파일과 비교한다. Rails를 부팅하지 않는다.
module ApiEffects
  DIRECTORY = File.expand_path('../fixtures/api_effects', __dir__).freeze
  SECRET_COLUMN = /token|password|secret|digest|(?:private|public)_key|webhook_url|\A(?:auth|p256dh|endpoint)\z/i
  TIMESTAMP_COLUMN = /\A[a-z0-9_]+_at\z/
  TIMESTAMP_VALUE = /\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2})?\z/
  TABLE_NAME = /\A[a-z0-9_]+\z/
  SENSITIVE_KEY = Regexp.union(ApiSnapshots::SECRET_KEY, SECRET_COLUMN)
  UUID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/
  # SecureRandom.urlsafe_base64(16).downcase를 FriendlyId의 parameterize로 다듬은 형식:
  # 소문자·숫자·`_`·`-` 최대 22자, 양끝 `-` 불가, 연속 `--` 불가.
  RANDOM_SLUG = /\A(?=.{1,22}\z)[a-z0-9_](?:[a-z0-9_]|-(?=[a-z0-9_]))*\z/
  WRITE_METHODS = %w[POST PUT PATCH DELETE].freeze
  MAIL_KEYS = %w[template to].freeze
  # 잘못 보고한 내용이 기준 파일에 남지 않도록 아는 메일 종류와 테스트 주소만 받는다. 새 메일을 비교하면 종류를 더한다.
  MAIL_TEMPLATES = %w[confirmation_instructions reset_password_instructions].freeze
  MAIL_RECIPIENT = /\A[a-z0-9._-]+@example\.com\z/

  class << self
    def exist?(name)
      File.file?(File.join(DIRECTORY, "#{name}.json"))
    end

    # 파일명이 아니라 실제 요청 JSON의 method와 스냅샷의 2xx 상태로 부수 효과 검증 대상을 판정한다.
    def required?(name, request: nil)
      request ||= ApiSnapshots.read_request!(name)
      return false unless WRITE_METHODS.include?(request['method'])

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

    def diff(before, after, jobs, mails: [], response: nil, redact: [], authorization: nil)
      mails.each { |mail| validate_mail!(mail) } # 아래 정렬이 형식을 믿으므로 먼저 검사한다.
      verify_denylisted_jti!(before, after, authorization) if authorization
      verify_inserted_refresh_token_digest!(before, after, response:) if redact.include?(%w[refresh_token])
      database = after.to_h { |table, rows| [ table, table_diff(before.fetch(table), rows) ] }.reject { |_, changes| changes.empty? }
      redact_inserted_post_slug!(database, response:, redact:) if post_slug_redacted?(redact)
      canonicalize({ 'database' => database, 'jobs' => jobs, 'mails' => mails }, ApiSnapshots::JsonSerializer.new)
    end

    # ActiveJob이 직렬화한 Job에서 구현과 무관한 부분만 남긴다. 실행마다 바뀌는 job_id 등은 뺀다.
    def job_entry(job)
      { 'job' => job['job_class'], 'queue' => job['queue_name'], 'arguments' => job['arguments'], 'scheduled_at' => job['scheduled_at'] }
    end

    # 메일 본문·토큰·링크 원문은 제외하고 종류와 받는 사람만 남긴다.
    def mail_entry(template:, to:)
      { 'template' => template.to_s, 'to' => Array(to).map(&:to_s).sort }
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
      return value if timestamp_column?(column, value)
      return '[REDACTED]' if SECRET_COLUMN.match?(column)

      value.is_a?(String) && UUID.match?(value) ? '[UUID]' : value
    end

    def timestamp_column?(column, value)
      TIMESTAMP_COLUMN.match?(column) && value.is_a?(String) && TIMESTAMP_VALUE.match?(value)
    end

    def post_slug_redacted?(redact)
      redact.include?(%w[post slug]) || redact.include?(%w[id])
    end

    # 응답의 refresh_token 원문이 DB에 삽입된 refresh_tokens.token_digest(SHA-256 hex)와 일치하는지 마스킹 전에 확인한다.
    def verify_inserted_refresh_token_digest!(before, after, response:)
      inserted = inserted_rows(before, after, 'refresh_tokens')
      body = parse_response_json(response)
      raw = body['refresh_token']
      matched = inserted.one? && raw.is_a?(String) && !raw.empty? &&
        inserted.first['token_digest'] == Digest::SHA256.hexdigest(raw)
      return if matched

      ApiSnapshots.fail_snapshot!('refresh token digest mismatch between response and database')
    end

    # 로그아웃이 폐기한 jti가 요청에 쓴 토큰의 것인지 마스킹 전에 확인한다.
    def verify_denylisted_jti!(before, after, authorization)
      inserted = inserted_rows(before, after, 'jwt_denylists')
      return if inserted.empty?

      claims = JSON.parse(authorization.split('.')[1].to_s.tr('-_', '+/').unpack1('m'))
      jti = claims['jti'] if claims.is_a?(Hash)
      return if jti && inserted.all? { |row| row['jti'] == jti }

      ApiSnapshots.fail_snapshot!('denylisted jti does not match the request token')
    rescue JSON::ParserError, EncodingError
      ApiSnapshots.fail_snapshot!('denylisted jti does not match the request token')
    end

    def inserted_rows(before, after, table)
      before_ids = before.fetch(table, []).to_set { |row| row['id'] }
      after.fetch(table, []).reject { |row| before_ids.include?(row['id']) }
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

    # 객체 키를 먼저 정규화한 뒤 Job·메일 배열을 정렬해, 구현별 키 순서나 등록 순서 차이를 없앤다.
    def canonicalize(effects, serializer)
      normalized = serializer.canonical(effects)
      jobs = normalized['jobs'].sort_by { |job| JSON.generate(job) }
      mails = normalized['mails']
        .map { |mail| mail.merge('to' => mail['to'].sort) }
        .sort_by { |mail| JSON.generate(mail) }
      normalized.merge('jobs' => jobs, 'mails' => mails)
    end

    def validate_effects!(effects)
      unless effects.is_a?(Hash) && effects['database'].is_a?(Hash) && effects['jobs'].is_a?(Array) && effects['mails'].is_a?(Array)
        ApiSnapshots.fail_snapshot!('invalid effects structure')
      end

      effects['database'].each do |table, changes|
        ApiSnapshots.fail_snapshot!('invalid effects structure') unless table.is_a?(String) && TABLE_NAME.match?(table)

        validate_table_changes!(changes)
      end
      effects['jobs'].each { |job| validate_safe_value!(job) }
      effects['mails'].each { |mail| validate_mail!(mail) }
    end

    # 메일에는 종류(template)와 받는 사람(to)만 허용해 본문·토큰·링크 원문이 남지 않게 한다.
    def validate_mail!(mail)
      unless mail.is_a?(Hash) && mail.keys.sort == MAIL_KEYS
        ApiSnapshots.fail_snapshot!('invalid mail entry in effects')
      end

      recipients = mail['to']
      return if MAIL_TEMPLATES.include?(mail['template']) && recipients.is_a?(Array) && recipients.any? &&
        recipients.all? { |recipient| recipient.is_a?(String) && MAIL_RECIPIENT.match?(recipient) }

      ApiSnapshots.fail_snapshot!('invalid mail entry in effects')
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
      return if TIMESTAMP_COLUMN.match?(column) && (value.nil? || timestamp_column?(column, value))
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
      parts << 'mails' unless serializer.dump(expected['mails']) == serializer.dump(actual['mails'])
      parts.sort
    end
  end
end
