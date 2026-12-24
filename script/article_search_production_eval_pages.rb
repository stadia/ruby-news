# frozen_string_literal: true

module ArticleSearchProductionEval
  module Pages
    NUMBERS = [ 1, 20, 100_000 ].freeze
    Sample = Data.define(:size, :total, :ms, :sql)

    class << self
      def measure(api:, &request)
        (api ? NUMBERS : [ 1 ]).to_h do |page|
          samples = Array.new(3) { sample(page, &request) }
          sizes = samples.map { |s| [ s.size, s.total ] }.uniq
          raise "반복 측정 중 건수 변동: #{page}페이지" unless sizes.one?

          size, total = sizes.first
          [ page, { ms: samples.map(&:ms).sort[1].round(1), sql: samples.map(&:sql).sort[1], size:, total: } ]
        end
      end

      def verify!(row)
        count = row.fetch("count")
        NUMBERS.each do |page|
          measured = row.fetch("pages").fetch(page.to_s)
          expected = (count - (page - 1) * PAGE_SIZE).clamp(0, PAGE_SIZE)
          next if measured.values_at("size", "total") == [ expected, count ]

          raise "목록 크기 또는 총건수 불일치: #{row.fetch('query')}, #{page}페이지"
        end
      end

      def summary(before, after)
        # 첫 페이지만 재던 과거 JSON과도 기존 품질 지표는 비교할 수 있다.
        unless [ before, after ].all? { |rows| rows.any? && rows.all? { |row| row.key?("pages") } }
          return [ "", "페이지별 기록이 없어 페이지 요약과 총건수 검증을 생략했다." ]
        end

        previous = before.index_by { |row| row.fetch("query") }
        raise "비교 대상 질의가 다릅니다" unless previous.keys.sort == after.pluck("query").sort

        pairs = after.map { |row| [ previous.fetch(row.fetch("query")), row ] }
        pairs.each { |pair| pair.each { |row| verify!(row) } }
        lines = [ "", "페이지 | 대상 | 질의 수 | 이전 ms p50/p95 · SQL p50 | 이후 ms p50/p95 · SQL p50", "--- | --- | --- | --- | ---" ]
        NUMBERS.each do |page|
          samples = pairs.map { |pair| pair.map { |row| row.fetch("pages").fetch(page.to_s) } }
          samples.group_by { |pair| cohort(page, pair) }.each do |label, group|
            lines << [ page, label, group.size, *group.transpose.map { |rows| statistics(rows) } ].join(" | ")
          end
        end
        lines
      end

      private

      def sample(page)
        sql = 0
        counter = lambda do |event|
          payload = event.payload
          sql += 1 unless payload[:cached] || %w[SCHEMA TRANSACTION].include?(payload[:name])
        end
        ActiveSupport::Notifications.subscribed(counter, "sql.active_record") do
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          size, total = yield(page)
          ms = (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000
          Sample.new(size:, total:, ms:, sql:)
        end
      end

      def cohort(page, pair)
        return "전체" unless page == 20

        pair.map { |sample| sample.fetch("size").positive? ? "결과" : "빈 목록" }.join(" → ")
      end

      def statistics(rows)
        times = rows.pluck("ms").sort
        median = (rows.size - 1) / 2
        "#{times[median]}/#{times[(rows.size * 0.95).ceil - 1]} · #{rows.pluck('sql').sort[median]}"
      end
    end
  end
end
