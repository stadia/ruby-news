# frozen_string_literal: true

# 실행 조건과 비교 방법: docs/quality/article-search-performance.md
require "json"
require "minitest/mock"
require_relative "article_search_benchmark_support"

module ArticleSearchBenchmark
  CASES = {
    common: [ "성능", 1 ], rare: [ "quasarprobe", 1 ], tech: [ "Solid Cable", 1 ],
    multi: [ "Rails 성능 개선", 1 ], japanese: [ "ブラウザ", 1 ], empty: [ "unfindableprobe", 1 ],
    deep: [ "성능", 90 ], outside: [ "성능", 1000 ],
    kamal: [ "Kamal", 1 ], rspec: [ "rspec", 1 ], claude: [ "Claude Code", 1 ],
    hotwire: [ "Hotwire Native", 1 ], natural: [ "Rails 앱을 AI 에이전트가 관리하게 하는 방법", 1 ]
  }.freeze
  SAMPLES = Integer(ENV.fetch("SAMPLES", "20"))
  OUTPUT = Rails.root.join("tmp/search-benchmark")
  DATABASE = "ra_news_search_bench_test"

  class << self
    def run
      verify_database!
      abort "SAMPLES는 양수여야 합니다" unless SAMPLES.positive?
      cases = selected_cases

      if [ Article, PgSearch::Document, Tag, ActsAsTaggableOn::Tagging ].all? { |model| model.count.zero? }
        seed
      end
      verify_corpus!

      OUTPUT.mkpath
      ActiveRecord::Base.uncached do
        metadata = {
          corpus: Corpus::HOST, samples: SAMPLES, cases: cases.keys,
          revision: `git rev-parse --short HEAD`.strip,
          candidate_pool: Articles::HybridSearch::CANDIDATE_POOL, **Corpus.stats(Article.connection),
          postgres: Article.connection.select_value("SHOW server_version"),
          shared_buffers: Article.connection.select_value("SHOW shared_buffers"),
          work_mem: Article.connection.select_value("SHOW work_mem"),
          jit: Article.connection.select_value("SHOW jit")
        }
        OUTPUT.join("meta.json").write(JSON.pretty_generate(metadata))
        puts metadata.to_json
        cases.each do |name, (query, page)|
          benchmark(name, query, page)
        end
        PredicateProbe.run(Article.connection, samples: SAMPLES, output: OUTPUT)
      end
    end

    def selected_cases
      return CASES unless ENV["BENCH_CASES"]

      names = ENV.fetch("BENCH_CASES").split(",").map(&:strip)
      abort "BENCH_CASES는 #{CASES.keys.join(', ')} 중 하나 이상이어야 합니다" if names.empty? || (names - CASES.keys.map(&:to_s)).any?

      CASES.slice(*names.map(&:to_sym))
    end

    def verify_database!
      abort "전용 테스트 DB에서만 실행하세요" unless Rails.env.test? && ENV["TEST_DATABASE_URL"].present?

      config = Article.connection_db_config.configuration_hash
      unless config[:adapter] == "postgresql" && config[:database] == DATABASE &&
             %w[localhost 127.0.0.1 ::1].include?(config[:host]) &&
             Article.connection.current_database == DATABASE
        abort "로컬 전용 테스트 DB에서만 실행하세요"
      end
    end

    def verify_corpus!
      docs = PgSearch::Document.where(searchable_type: "Article", searchable_id: Article.select(:id))
      stats = Corpus.stats(Article.connection)
      unless Article.count == Corpus::ROWS && Article.where(host: Corpus::HOST).count == Corpus::ROWS &&
             PgSearch::Document.count == Corpus::ROWS && docs.count == Corpus::ROWS &&
             stats.fetch("distinct_articles") == Corpus::ROWS &&
             stats.fetch("min_chars") >= Corpus::BODY_CHARS - 5000 &&
             stats.fetch("max_chars") <= Corpus::BODY_CHARS + 5100 &&
             stats.fetch("avg_chars").between?(Corpus::BODY_CHARS - 100, Corpus::BODY_CHARS + 100) &&
             Tag.count == 1 && ActsAsTaggableOn::Tagging.count == 300
        abort "긴 문서 전용 코퍼스가 아닙니다. 기존 데이터를 변경하지 말고 빈 전용 DB를 새로 생성하세요"
      end
    end

    def seed
      connection = Article.connection
      connection.transaction do
        connection.execute(<<~SQL)
          INSERT INTO articles (title, title_ko, body, slug, host, url, origin_url, published_at, created_at, updated_at, embedding)
          SELECT 'Article ' || i, '기사 ' || i || CASE WHEN i % 12 = 0 THEN ' 성능' ELSE '' END,
            #{Corpus.body_sql},
            'bench-' || i, '#{Corpus::HOST}', 'https://#{Corpus::HOST}/' || i, 'https://#{Corpus::HOST}/' || i,
            timestamp '2026-01-01' + i * interval '1 minute', now(), now(),
            CASE WHEN i <= 256 THEN (ARRAY[1::real, i::real / 100] || array_fill(0::real, ARRAY[3070]))::halfvec END
          FROM generate_series(1, #{Corpus::ROWS}) i;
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
          plans = explain(name, statements)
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
          summary = samples.transform_values { |times| percentiles(times) }
          data = { name:, query:, page:, samples: SAMPLES, count: expected.first, ids: expected.last,
                   queries: statements.size, plans:, **summary }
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

    def percentiles(times)
      sorted = times.sort
      [ 0.5, 0.95 ].map { |p| sorted.fetch((p * sorted.size).ceil - 1).round(2) }
    end

    def explain(name, statements)
      kinds = Hash.new(0)
      statements.filter_map do |payload|
        sql = payload[:sql]
        next unless sql.include?("search_sources") || sql.include?("concept_hits") || sql.include?("<=>")

        kind = if sql.include?("<=>") then "vector"
        elsif sql.match?(/COUNT\(\*\) OVER/i) then "window"
        elsif sql.match?(/COUNT\(\*\)/i) then "count"
        else "page"
        end
        next unless sql.match?(/\A(?:WITH|SELECT)\b/i)

        kinds[kind] += 1
        suffix = kinds.fetch(kind) == 1 ? kind : "#{kind}-#{kinds.fetch(kind)}"
        filename = "#{name}-#{suffix}.json"
        plan = Plans.capture(Article.connection, sql, payload[:binds])
        OUTPUT.join(filename).write(JSON.pretty_generate(plan))
        { kind:, file: filename, **Plans.summary(plan) }
      end
    end
  end
end

ArticleSearchBenchmark.run if $PROGRAM_NAME == __FILE__
