# frozen_string_literal: true

# 실행 조건과 비교 방법: docs/quality/article-search-performance.md
require "minitest/mock"

module ArticleSearchBenchmark
  CASES = {
    common: [ "성능", 1 ], rare: [ "quasarprobe", 1 ], tech: [ "Solid Cable", 1 ],
    multi: [ "Rails 성능 개선", 1 ], japanese: [ "ブラウザ", 1 ], empty: [ "unfindableprobe", 1 ],
    deep: [ "성능", 90 ]
  }.freeze
  SAMPLES = Integer(ENV.fetch("SAMPLES", "20"))
  OUTPUT = Rails.root.join("tmp/search-benchmark")

  class << self
    def run
      abort "전용 테스트 DB에서만 실행하세요" unless Rails.env.test? && Article.connection.current_database == "ra_news_search_bench_test"

      if [ Article, PgSearch::Document, Tag, ActsAsTaggableOn::Tagging ].all? { |model| model.count.zero? }
        seed
      elsif Article.count.zero?
        abort "빈 DB가 아닙니다(pg_search_documents/tags/taggings 잔여 데이터 존재). 전용 DB를 새로 생성한 뒤 실행하세요"
      end
      abort "고정 데이터가 필요합니다" unless Article.count == 6000 && Article.where(host: "search-bench.example").count == 6000

      OUTPUT.mkpath
      ActiveRecord::Base.uncached do
        CASES.each do |name, (query, page)|
          benchmark(name, query, page)
        end
      end
    end

    def seed
      connection = Article.connection
      connection.transaction do
        connection.execute(<<~SQL)
          INSERT INTO articles (title, title_ko, body, slug, host, url, origin_url, published_at, created_at, updated_at, embedding)
          SELECT 'Article ' || i, '기사 ' || i || CASE WHEN i % 12 = 0 THEN ' 성능' ELSE '' END,
            concat_ws(' ', repeat(md5(i::text) || ' ', 12),
              CASE WHEN i % 4 = 0 THEN '성능' END, CASE WHEN i % 5 = 0 THEN 'Rails' END,
              CASE WHEN i % 8 = 0 THEN '개선' END, CASE WHEN i % 20 = 0 THEN 'Solid Cable' END,
              CASE WHEN i % 30 = 0 THEN 'ブラウザ' END, CASE WHEN i % 1000 = 0 THEN 'interquasarprobefoo' END),
            'bench-' || i, 'search-bench.example', 'https://search-bench.example/' || i, 'https://search-bench.example/' || i,
            timestamp '2026-01-01' + i * interval '1 minute', now(), now(),
            CASE WHEN i <= 256 THEN (ARRAY[1::real, i::real / 100] || array_fill(0::real, ARRAY[3070]))::halfvec END
          FROM generate_series(1, 6000) i;
          INSERT INTO pg_search_documents (searchable_id, searchable_type, content, tsvector_content_tsearch, created_at, updated_at)
          SELECT id, 'Article', content, to_tsvector('korean', content), now(), now()
          FROM (SELECT id, concat_ws(' ', title, title_ko, body) AS content FROM articles) docs;
          INSERT INTO tags (name, created_at, updated_at) VALUES ('Solid Cable', now(), now());
          INSERT INTO taggings (taggable_id, taggable_type, tag_id, context, created_at)
          SELECT articles.id, 'Article', tags.id, 'tags', now() FROM articles CROSS JOIN tags
          WHERE tags.name = 'Solid Cable' AND split_part(slug, '-', 2)::integer % 20 = 1;
        SQL
      end
      %w[articles pg_search_documents tags taggings].each { |table| connection.execute("VACUUM ANALYZE #{table}") }
    end

    def benchmark(name, query, page)
      cache = ActiveSupport::Cache::MemoryStore.new
      calls = 0
      embed = lambda do |*, model:, dimensions:|
        calls += 1
        vector = Array.new(dimensions, 0.0)
        vector[0] = name == :empty ? -1.0 : 1.0
        RubyLLM::Embedding.new(model:, vectors: vector)
      end
      Rails.stub(:cache, cache) do
        RubyLLM.stub(:embed, embed) do
          3.times { search(query, page) }
          statements = []
          expected = search(query, page, statements)
          explain(name, statements)
          samples = { hit: [], miss: [] }
          SAMPLES.times do
            samples.each do |mode, times|
              cache.clear if mode == :miss
              before = calls
              sql = []
              start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
              result = search(query, page, sql)
              times << (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1000
              raise "결과 불일치" unless result == expected && sql.size == statements.size
              raise "캐시 상태 불일치" unless calls - before == (mode == :miss ? 1 : 0)
            end
          end
          summary = samples.transform_values do |times|
            [ 0.5, 0.95 ].map { |p| times.sort.fetch((p * times.size).ceil - 1).round(2) }
          end
          data = { name:, samples: SAMPLES, count: expected.first, ids: expected.last, queries: statements.size, **summary }
          OUTPUT.join("#{name}.json").write(JSON.pretty_generate(data))
          puts data.to_json
          $stdout.flush
        end
      end
    end

    def search(query, page, sql = [])
      record = lambda do |event|
        payload = event.payload
        sql << payload unless %w[SCHEMA TRANSACTION].include?(payload[:name]) || payload[:cached]
      end
      ActiveSupport::Notifications.subscribed(record, "sql.active_record") do
        result = if Articles::Search.method(:index_html).parameters.include?([ :keyreq, :pagy ])
          # 이전 Pagy offset 경로도 같은 스크립트로 측정한다.
          Articles::Search.index_html(search: query, pagy: lambda do |relation|
            pagy = Pagy::Offset.new(count: relation.count(:all), page:, limit: Pagy::OPTIONS.fetch(:limit))
            [ pagy, pagy.records(relation) ]
          end)
        else
          Articles::Search.index_html(search: query, page:)
        end
        [ result.pagy.count, result.articles.map(&:id) ]
      end
    end

    def explain(name, statements)
      statements.each do |payload|
        sql = payload[:sql]
        next unless sql.include?("search_sources") || sql.include?("<=>")

        kind = if sql.include?("<=>") then "vector"
        elsif sql.match?(/COUNT\(\*\) OVER/i) then "window"
        elsif sql.match?(/COUNT\(\*\)/i) then "count"
        else "page"
        end
        next unless sql.match?(/\A(?:WITH|SELECT)\b/i)

        plan = Article.connection.explain(sql, payload[:binds], [ :analyze, :buffers, "FORMAT JSON" ])
        # PostgreSQL 어댑터의 표 머리글과 행 수 표시를 제외한 JSON 배열만 저장한다.
        OUTPUT.join("#{name}-#{kind}.json").write(JSON.pretty_generate(JSON.parse(plan[/\[.*\]/m])))
      end
    end
  end
end

ArticleSearchBenchmark.run
