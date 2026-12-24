# typed: false
# frozen_string_literal: true

require 'json'
require_relative 'api_snapshots'

# 요청 하나가 남긴 DB 변경과 Job 등록을 기준 파일과 비교한다. Rails를 부팅하지 않는다.
module ApiEffects
  DIRECTORY = File.expand_path('../fixtures/api_effects', __dir__).freeze
  SECRET_COLUMN = /token|password|secret|digest|(?:private|public)_key|webhook_url|\A(?:auth|p256dh|endpoint)\z/
  UUID = /\A\h{8}-\h{4}-\h{4}-\h{4}-\h{12}\z/

  class << self
    def exist?(name)
      File.file?(File.join(DIRECTORY, "#{name}.json"))
    end

    # 앱 테이블 전체의 행. 바뀌지 않아야 할 테이블이 바뀐 것도 찾으려고 모두 읽는다.
    def capture(connection)
      ApiSnapshots.app_tables(connection).to_h do |table|
        rows = connection.exec("SELECT to_jsonb(t) FROM ra_news.#{table} t ORDER BY id").column_values(0)
        [ table, rows.map { |row| JSON.parse(row) } ]
      end
    end

    def diff(before, after, jobs)
      database = after.to_h { |table, rows| [ table, table_diff(before.fetch(table), rows) ] }.reject { |_, changes| changes.empty? }
      # 서로 무관한 Job의 등록 순서는 계약이 아니다.
      { 'database' => database, 'jobs' => jobs.sort_by { |job| JSON.generate(job) } }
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
      file.write(serializer.dump(effects))
      expected = JSON.parse(file.read)
      return if serializer.dump(expected) == serializer.dump(effects)

      ApiSnapshots.fail_snapshot!("effects mismatch: #{name}.json (differs in: #{mismatched_parts(expected, effects).join(', ')})")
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

    def mismatched_parts(expected, actual)
      tables = [ expected, actual ].map { |effects| effects.fetch('database', {}) }
      parts = tables.flat_map(&:keys).uniq.reject { |table| tables[0][table] == tables[1][table] }
      parts << 'jobs' unless expected['jobs'] == actual['jobs']
      parts.sort
    end
  end
end
