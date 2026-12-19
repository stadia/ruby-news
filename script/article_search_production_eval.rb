# frozen_string_literal: true

# 운영 데이터 검색 전후 비교. 방법과 결과: docs/quality/article-search-production-eval.md
#   실행: MODE=run LABEL=after bin/rails runner script/article_search_production_eval.rb
#   비교: MODE=compare BEFORE=before AFTER=after bin/rails runner script/article_search_production_eval.rb
# DB는 세션 단위 read-only로만 연다. 질의 임베딩은 tmp/search-eval/embeddings.json에 캐시해
# 전후 버전이 같은 벡터를 쓰게 하며, READONLY_EMB=1이면 캐시에 없는 질의에서 멈춘다.
require "json"

module ArticleSearchProductionEval
  # 다른 워크트리(이전 커밋)에서 실행해도 같은 결과·임베딩 캐시를 쓰도록 EVAL_DIR로 고정할 수 있다.
  OUTPUT = Pathname(ENV.fetch("EVAL_DIR") { Rails.root.join("tmp/search-eval").to_s })
  EMBEDDINGS = OUTPUT.join("embeddings.json")
  PAGE_SIZE = 15
  TOP = 100
  # 범주, 질의, 제목 적중 판정 표기(소문자, 별칭 포함; 비면 판정 생략)
  QUERIES = File.readlines(File.join(__dir__, "article_search_production_eval.tsv"), chomp: true)
                 .reject { |line| line.empty? || line.start_with?("#") }
                 .map { |line| line.split("\t", -1).then { |category, query, needles| [ category, query, needles.to_s.split("|") ] } }
                 .freeze

  class << self
    def main
      case ENV.fetch("MODE")
      when "run"
        read_only!
        OUTPUT.mkpath
        run(ENV.fetch("LABEL"))
      when "compare" then puts compare(ENV.fetch("BEFORE"), ENV.fetch("AFTER"))
      else abort "MODE는 run 또는 compare"
      end
    end

    def read_only!
      connection = ActiveRecord::Base.connection
      connection.execute("SET SESSION default_transaction_read_only = on")
      abort "read-only 세션을 확인하지 못했습니다" unless connection.select_value("SHOW default_transaction_read_only") == "on"
    end

    def run(label)
      embeddings = EMBEDDINGS.exist? ? JSON.parse(EMBEDDINGS.read) : {}
      stub_embeddings(embeddings)
      rows = ActiveRecord::Base.uncached { QUERIES.map { |category, query, needles| measure(category, query, needles, embeddings) } }
      OUTPUT.join("#{label}.json").write(JSON.pretty_generate(meta: meta(label), rows:))
      EMBEDDINGS.write(JSON.generate(embeddings))
      warn "#{label}: #{rows.size}개 질의 → #{OUTPUT.join("#{label}.json")}"
    end

    def meta(label)
      { label:, revision: `git rev-parse --short HEAD`.strip, measured_at: Time.current.iso8601,
        articles: Article.kept.confirmed.count, timing: api_timing? ? "api" : "relation",
        page_size: api_timing? ? Pagy::OPTIONS.fetch(:limit) : PAGE_SIZE }
    end

    # API 경로(페이지 + COUNT(*) OVER + 기사 로드, 범위 밖 COUNT 폴백)는 index_html이 page:를 받는 버전에서만 잰다.
    # 그 전 버전(pagy: 필수)은 목록 쿼리와 count(:all)을 따로 잰다. 두 방식의 시간은 compare가 비교하지 않는다.
    def api_timing?
      defined?(Articles::Search) && Articles::Search.respond_to?(:index_html) &&
        Articles::Search.method(:index_html).parameters.any? { |_, name| name == :page }
    end

    def stub_embeddings(cache)
      Articles::HybridSearch.singleton_class.prepend(Module.new do
        define_method(:query_embedding) do |term|
          cached = cache[term]
          next cached if cached.is_a?(Array) && !cached.empty?
          raise "임베딩 캐시에 유효한 벡터가 없는 질의: #{term}" if ENV["READONLY_EMB"] == "1"

          vector = super(term)
          raise "질의 임베딩 생성 실패: #{term}" if vector.nil? || vector.empty?

          cache[term] = vector
        end
      end)
    end

    def measure(category, query, needles, embeddings)
      relation = -> { Articles::Query.index_html(query).except(:includes, :preload) }
      tiered = Article.respond_to?(:tiered_search_for) && !Articles::Searchable.explicit_syntax?(query)
      concepts = Articles::Searchable.normalize_concepts(query)&.first&.size if tiered
      ranked_tiers = tiers_by_id(relation.call, concepts) if tiered
      ids = ranked_tiers ? ranked_tiers.keys : relation.call.pluck(Arel.sql("articles.id"))
      pages = Pages.measure_pages(query, relation, ids.size)
      { category:, query:, count: ids.size, ids: ids.first(TOP), ms: pages.fetch("first").fetch(:ms), page_timings: pages,
        title_hits: title_hits(ids, needles), tiers: tier_counts(ranked_tiers, concepts), nearest_ranks: nearest_ranks(query, ids, embeddings),
        nearest: Nearest.detail(query, ids, ranked_tiers, embeddings), semantic_first_page: Nearest.semantic_first_page(ids, ranked_tiers) }
    end

    # ID와 단계는 같은 정렬된 조회에서 얻는다. 측정 도중 기사가 폐기되어도 단계 집계와 순위가 어긋나지 않는다.
    def tiers_by_id(relation, concepts)
      # 개념 정규화를 생략한 긴 질의에는 search_hits가 없고 의미 후보만 남는다.
      return relation.pluck(Arel.sql("articles.id")).index_with(0) if concepts.nil?

      relation.pluck(Arel.sql("articles.id"), "search_hits.matched").to_h do |id, count|
        [ id, if count.zero? then 0 elsif count >= concepts then 2 else 1 end ]
      end
    end

    def tier_counts(ranked_tiers, concepts)
      return unless ranked_tiers

      counts = ranked_tiers.values.tally
      { concepts: concepts.to_i, full: counts.fetch(2, 0), partial: counts.fetch(1, 0), semantic: counts.fetch(0, 0) }
    end

    # 의미상 가장 가까운 10개(임계값 없이 HNSW 최근접)가 최종 결과에서 몇 위인지. 결과에 없으면 nil.
    def nearest_ranks(query, ids, embeddings)
      vector = embeddings[query]
      return unless vector

      nearest = Article.kept.confirmed.nearest_neighbors(:embedding, vector, distance: "cosine").limit(10).pluck(:id)
      positions = ids.each_with_index.to_h
      nearest.map { |id| positions[id]&.+(1) }
    end

    def compare(before_label, after_label)
      before = load(before_label)
      after = load(after_label)
      # timing이 없는 결과는 이 구분 이전의 relation 측정이다.
      timings = [ before, after ].map { |data| data[:meta].fetch("timing", "relation") }
      same_timing = timings.uniq.one?
      lines = [ "#{before[:meta]["revision"]} → #{after[:meta]["revision"]} (기사 #{after[:meta]["articles"]}건, #{after[:meta]["measured_at"]})", "",
                "질의 | 건수 | 상위 10 제목 적중 | 전체·일부·의미 | 최근접 10의 순위 | ms", "--- | --- | --- | --- | --- | ---" ]
      hits = [ 0, 0 ]
      after[:rows].each do |row|
        old = before[:rows].find { |candidate| candidate["query"] == row["query"] } or next
        hit = [ old, row ].map { |measured| measured.fetch("title_hits") { abort "제목 적중 기록이 없습니다. 두 버전에서 MODE=run을 다시 실행하세요." } }
        hits = hits.zip(hit).map { |sum, value| sum + value.to_i } if hit.all?
        lines << [ row["query"], "#{old["count"]} → #{row["count"]}", hit.all? ? hit.join(" → ") : "—",
                   [ old, row ].map { |measured| tier_label(measured["tiers"]) }.join(" → "),
                   ranks_label(row["nearest_ranks"]), same_timing ? "#{old["ms"]} → #{row["ms"]}" : "—" ].join(" | ")
      end
      lines << "" << "제목 적중 합계: #{hits.join(" → ")}"
      lines << "측정 방식이 달라(#{timings.join(" → ")}) 응답 시간은 비교하지 않았다." unless same_timing
      lines += Pages.page_comparison(before, after) if same_timing
      (lines + Nearest.moves(before[:rows], after[:rows])).join("\n")
    end


    def load(label)
      data = JSON.parse(OUTPUT.join("#{label}.json").read)
      { meta: data.fetch("meta"), rows: data.fetch("rows") }
    end

    def title_hits(ids, needles)
      return if needles.empty?

      Article.where(id: ids.first(10)).pluck(:title, :title_ko, :title_ja).count do |titles|
        text = titles.compact.join(" ").downcase
        needles.any? { |needle| text.include?(needle) }
      end
    end

    def tier_label(tiers)
      tiers ? tiers.values_at("full", "partial", "semantic").join("·") : "—"
    end

    def ranks_label(ranks)
      ranks ? ranks.map { |rank| rank || "-" }.join(",") : "—"
    end
  end

  # 페이지별 계측과 비교. 순위·적중률 조회의 시간은 여기에 포함하지 않는다.
  module Pages
    DEEP_PAGE = 20
    OVERFLOW_PAGE = 100_000
    PAGE_CASES = { "first" => 1, "deep" => DEEP_PAGE, "overflow" => OVERFLOW_PAGE }.freeze

    class << self
      # page=20도 범위 밖인 희소 질의는 깊은 페이지 통계에서 제외한다.
      # 초기 순위 조회 뒤 데이터가 변해 실제 페이지 경로가 달라진 경우도 비교에서 제외한다.
      def measure_pages(query, relation, count)
        limit = ArticleSearchProductionEval.api_timing? ? Pagy::OPTIONS.fetch(:limit) : PAGE_SIZE
        PAGE_CASES.each_with_object({}) do |(name, page), pages|
          next if name == "deep" && count <= (page - 1) * limit
          next if name == "overflow" && count > (page - 1) * limit

          measurement = measure_page(query, relation, page, limit)
          next if name == "deep" && measurement.fetch(:returned).include?(0)
          next if name == "overflow" && measurement.fetch(:returned).any?(&:positive?)

          pages[name] = measurement
        end
      end

      def measure_page(query, relation, page, limit)
        samples = Array.new(3) do
          sql_count = 0
          capture = ->(event) {
            sql_count += 1 unless event.payload[:cached] || %w[SCHEMA TRANSACTION].include?(event.payload[:name])
          }
          started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          returned = ActiveSupport::Notifications.subscribed(capture, "sql.active_record") do
            if ArticleSearchProductionEval.api_timing?
              Articles::Search.index_html(search: query, page:).articles.size
            else
              ids = relation.call.limit(limit).offset((page - 1) * limit).pluck(Arel.sql("articles.id"))
              relation.call.count(:all)
              ids.size
            end
          end
          [ (Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000, sql_count, returned ]
        end
        times, queries, returned = samples.transpose
        { page:, ms: times.sort[1].round(1), sql_count: queries.sort[1], returned: }
      end

      def page_comparison(before, after)
        unless before[:meta]["page_size"] && before[:meta]["page_size"] == after[:meta]["page_size"]
          return [ "", "페이지별 비교: 동일 page_size의 새 측정 JSON 2개 필요" ]
        end

        pairs = after[:rows].filter_map do |row|
          old = before[:rows].find { |candidate| candidate["query"] == row["query"] }
          [ old, row ] if old
        end
        lines = [ "", "## 페이지별 응답 시간(ms) / SQL 수", "",
                  "질의 | 첫 페이지 | 깊은 페이지(#{DEEP_PAGE}) | 범위 밖(#{OVERFLOW_PAGE})",
                  "--- | --- | --- | ---" ]
        pairs.each do |old, row|
          cells = PAGE_CASES.keys.map do |name|
            measurements = comparable_pages(old, row, name)
            measurements ? measurements.map { |value| "#{value.fetch("ms")} / #{value.fetch("sql_count")}" }.join(" → ") : "—"
          end
          lines << ([ row["query"] ] + cells).join(" | ")
        end
        lines + page_summary(pairs)
      end

      def page_summary(pairs)
        lines = [ "", "페이지 | 비교 질의 수 | p50(ms) | p95(ms) | SQL 수 p50", "--- | --- | --- | --- | ---" ]
        PAGE_CASES.each_key do |name|
          measurements = pairs.filter_map { |old, row| comparable_pages(old, row, name) }
          next if measurements.empty?

          left, right = measurements.transpose
          values = [ [ "ms", 0.5 ], [ "ms", 0.95 ], [ "sql_count", 0.5 ] ].map do |key, percentile|
            [ left, right ].map { |sample| nearest_rank(sample.map { |value| value.fetch(key) }, percentile) }.join(" → ")
          end
          lines << ([ name, measurements.size ] + values).join(" | ")
        end
        lines
      end

      def comparable_pages(old, row, name)
        values = [ old, row ].map { |item| item.dig("page_timings", name) }
        values if values.all? && values.map { |value| value["page"] }.uniq.one?
      end

      def nearest_rank(values, percentile)
        values.sort.fetch((values.size * percentile).ceil - 1)
      end
    end
  end

  # 최근접 후보의 단계 이동 기록과 비교(#1369). 같은 벡터면 두 버전의 최근접 후보 ID가 같다.
  module Nearest
    TIER_NAMES = { 2 => "전체", 1 => "일부", 0 => "의미" }.freeze

    class << self
      # 최근접 10개 각각의 단계, 단계 안 순위, 최종 순위(결과에 없으면 nil).
      def detail(query, ids, tiers, embeddings)
        vector = embeddings[query]
        return unless vector

        tier_ranks = {}
        ids.group_by { |id| tiers[id] }.each_value { |group| group.each_with_index { |id, index| tier_ranks[id] = index + 1 } } if tiers
        positions = ids.each_with_index.to_h
        Article.kept.confirmed.nearest_neighbors(:embedding, vector, distance: "cosine").limit(10).pluck(:id).map do |id|
          { id:, tier: tiers&.fetch(id, nil), tier_rank: tier_ranks[id], rank: positions[id]&.+(1) }
        end
      end

      def semantic_first_page(ids, tiers)
        tiers && ids.first(PAGE_SIZE).select { |id| tiers[id] == 0 }
      end

      # 단계·단계 안 순위·최종 순위가 바뀐 후보만, 의미 전용 첫 페이지는 바뀐 질의만 적는다.
      def moves(before_rows, after_rows)
        lines = [ "", "## 최근접 후보 이동 (단계 단계안순위 / 최종 순위)", "" ]
        after_rows.each do |row|
          old = before_rows.find { |candidate| candidate["query"] == row["query"] }
          next unless old && old["nearest"] && row["nearest"]

          changes = candidate_moves(old["nearest"], row["nearest"])
          pages = [ old, row ].map { |measured| measured["semantic_first_page"] }
          changes << "의미 전용 첫 페이지: #{pages.map { |page| page&.any? ? page.join(",") : "없음" }.join(" → ")}" if pages.uniq.size > 1
          lines << "- #{row["query"]}: #{changes.join("; ")}" if changes.any?
        end
        lines
      end

      def candidate_moves(before, after)
        previous = before.to_h { |item| [ item["id"], item ] }
        after.filter_map do |item|
          was = previous[item["id"]]
          next if was.nil? || was.values_at("tier", "tier_rank", "rank") == item.values_at("tier", "tier_rank", "rank")

          "#{item["id"]}: #{position_label(was)} → #{position_label(item)}"
        end
      end

      def position_label(item)
        return "결과 밖" unless item["rank"]

        "#{TIER_NAMES.fetch(item["tier"], "—")} #{item["tier_rank"] || "-"}위 / #{item["rank"]}위"
      end
    end
  end
end

ArticleSearchProductionEval.main if $PROGRAM_NAME == __FILE__
