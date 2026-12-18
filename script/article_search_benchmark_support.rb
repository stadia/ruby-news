# frozen_string_literal: true

module ArticleSearchBenchmark
  module Corpus
    ROWS = 6000
    BODY_CHARS = 20_862
    HOST = "search-bench-v2.example"

    class << self
      # 문서마다 길이(약 1.6만~2.6만 자)와 문단 순서/식별자가 다르다.
      # 단순 repeat(md5(...))는 TOAST 압축과 바이그램 분포를 비현실적으로 만든다.
      # 키워드/부분 일치 노이즈를 먼저 배치하므로 길이를 잘라도 분포가 보존된다.
      def body_sql
        <<~SQL
          left(concat_ws(' ',
            CASE WHEN i % 4 = 0 THEN '성능' END,
            CASE WHEN i % 5 = 0 THEN 'Rails' WHEN i % 5 = 1 THEN 'guardrails' END,
            CASE WHEN i % 8 = 0 THEN '개선' END,
            CASE WHEN i % 20 = 0 THEN 'Solid Cable Kamal' END,
            CASE WHEN i % 30 = 0 THEN 'ブラウザ' END,
            CASE WHEN i % 1000 = 0 THEN 'quasarprobe' WHEN i % 1000 = 1 THEN 'interquasarprobefoo' END,
            CASE WHEN i % 10 = 0 THEN 'RSpec' WHEN i % 10 = 1 THEN 'perspective' END,
            CASE WHEN i % 5 = 0 THEN 'Native' WHEN i % 10 = 3 THEN 'alternative' END,
            CASE WHEN i % 4 <> 3 THEN 'Code' WHEN i % 12 = 3 THEN 'codebase' END,
            CASE WHEN i % 7 = 0 THEN 'Claude' END,
            CASE WHEN i % 9 = 0 THEN 'Hotwire' END,
            CASE WHEN i % 6 = 0 THEN 'AI 에이전트' END,
            CASE WHEN i % 7 = 0 THEN '앱 운영 방법' END,
            CASE WHEN i % 11 = 0 THEN '관리하는 방법' END,
            CASE WHEN i % 100 < 56 THEN 'Kafka example manual local' END,
            (SELECT string_agg(concat_ws(' ',
              (ARRAY[
                'The server processes requests and records the response latency.',
                '배포 환경의 변경 내용을 확인하고 요청 실패 원인을 분석한다.',
                'Each worker reads pending tasks and updates the transaction.',
                'データベースの接続と処理結果を確認する。',
                'The extension provides a stable interface for the client.',
                'Queries use an index and return the selected records.',
                '실행 결과를 비교하고 변경 사항을 문서에 기록한다.',
                'The application loads settings and validates the input.'
              ])[1 + (i + n * 3 + n * n) % 8],
              md5(i::text || ':' || n::text),
              (ARRAY[
                'Inspect the output before releasing a new revision.',
                'Concurrent requests share a limited pool of connections.',
                '設定を確認してから処理を再実行する。',
                'A message is written to the log when processing fails.',
                '새로운 요청은 이전 상태와 분리하여 확인한다.'
              ])[1 + (i * 3 + n * 7) % 5]
            ), chr(10) ORDER BY n) FROM generate_series(1, 400) n)
          ), #{BODY_CHARS} + (i % 21 - 10) * 500)
        SQL
      end

      def stats(connection)
        connection.select_one(<<~SQL)
          SELECT count(*) AS documents, count(DISTINCT searchable_id) AS distinct_articles,
                 min(char_length(content)) AS min_chars, max(char_length(content)) AS max_chars,
                 round(avg(char_length(content)), 1)::float AS avg_chars,
                 round(avg(octet_length(content)), 1)::float AS avg_bytes,
                 round(avg(pg_column_size(content)), 1)::float AS avg_stored_bytes
          FROM pg_search_documents WHERE searchable_type = 'Article'
        SQL
      end
    end
  end

  module Plans
    class << self
      def capture(connection, sql, binds = [])
        plan = connection.explain(sql, binds, [ :analyze, :buffers, "FORMAT JSON" ])
        # PostgreSQL 어댑터의 표 머리글과 행 수 표시를 제외한 JSON 배열만 저장한다.
        JSON.parse(plan[/\[.*\]/m])
      end

      def summary(plan)
        result = plan.fetch(0)
        root = result.fetch("Plan")
        {
          execution_ms: result.fetch("Execution Time"),
          shared_hit_blocks: root.fetch("Shared Hit Blocks", 0),
          shared_read_blocks: root.fetch("Shared Read Blocks", 0),
          temp_written_blocks: root.fetch("Temp Written Blocks", 0),
          document_heap_scans: nodes(root).filter_map do |node|
            heap_scan(node) if node["Node Type"] == "Bitmap Heap Scan" && node["Relation Name"] == "pg_search_documents"
          end
        }
      end

      private

      def nodes(node)
        [ node ] + node.fetch("Plans", []).flat_map { |child| nodes(child) }
      end

      def heap_scan(node)
        loops = node.fetch("Actual Loops")
        {
          recheck_cond: node["Recheck Cond"],
          loops:,
          # Actual Total Time/Rows는 루프당 평균이다. 시간은 자식 포함이며 recheck만의 시간이 아니다.
          inclusive_ms: (node.fetch("Actual Total Time") * loops).round(3),
          rows: node.fetch("Actual Rows") * loops,
          rows_removed_by_index_recheck: node.fetch("Rows Removed by Index Recheck", 0) * loops,
          exact_heap_blocks: node.fetch("Exact Heap Blocks", 0),
          lossy_heap_blocks: node.fetch("Lossy Heap Blocks", 0),
          shared_hit_blocks: node.fetch("Shared Hit Blocks", 0),
          shared_read_blocks: node.fetch("Shared Read Blocks", 0),
          bitmap_indexes: nodes(node).filter_map do |child|
            next unless child["Node Type"] == "Bitmap Index Scan"

            { index: child.fetch("Index Name"), candidate_rows: child.fetch("Actual Rows") * child.fetch("Actual Loops") }
          end
        }
      end
    end
  end

  # #1371의 이전 본문 LIKE와 FTS를 독립 측정한다. 실제 검색 경로/설정은 바꾸지 않는다.
  module PredicateProbe
    TERMS = %w[Kamal rspec native code rails].freeze

    class << self
      def run(connection, samples:, output:)
        TERMS.each do |term|
          data = measure(connection, term, samples:, output:)
          output.join("predicate-#{term.downcase}.json").write(JSON.pretty_generate(data))
          puts data.to_json
          $stdout.flush
        end
      end

      def measure(connection, term, samples:, output:)
        base = "SELECT searchable_id FROM pg_search_documents WHERE searchable_type = 'Article' AND "
        statements = {
          fts: base + "tsvector_content_tsearch @@ websearch_to_tsquery('korean', #{connection.quote(term)})",
          like: base + "lower(content) LIKE lower(#{connection.quote("%#{Article.sanitize_sql_like(term)}%")})"
        }
        ids = statements.transform_values do |sql|
          3.times { connection.select_values(sql) }
          connection.select_values(sql).uniq.sort
        end
        times = { fts: [], like: [] }
        samples.times do
          statements.each do |mode, sql|
            started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            actual = connection.select_values(sql)
            times.fetch(mode) << (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000
            raise "조건별 결과 불일치: #{term} #{mode}" unless actual.uniq.sort == ids.fetch(mode)
          end
        end
        measurements = statements.to_h do |mode, sql|
          plan = Plans.capture(connection, sql)
          output.join("predicate-#{term.downcase}-#{mode}-plan.json").write(JSON.pretty_generate(plan))
          [ mode, { count: ids.fetch(mode).size, ms: ArticleSearchBenchmark.percentiles(times.fetch(mode)), **Plans.summary(plan) } ]
        end
        { term:, samples:, like_only: (ids.fetch(:like) - ids.fetch(:fts)).size,
          fts_only: (ids.fetch(:fts) - ids.fetch(:like)).size, **measurements }
      end
    end
  end
end
