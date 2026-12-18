# frozen_string_literal: true

module ArticleSearchQuality
  # 같은 주제는 가까운 각도에 둔다. 거리 동률을 피하고 나머지 차원은 0으로 채운다.
  # 키 => [제목, 본문, 각도(도; nil이면 임베딩 없음), 태그]
  CORPUS = {
    cable: [ "A deep dive into Solid Cable", "Rails websocket adapter", 3 ],
    objects: [ "Solid Objects", "Durable objects for Rails", 0 ],
    queue: [ "Solid Queue", "Background jobs", 26 ],
    speed: [ "Rails 성능 개선", "느린 SQL 분석", 60 ],
    tuning: [ "Rails 튜닝", "성능 측정", 74 ],
    rails: [ "Rails 설치", "개발 환경", 95 ],
    browser: [ "ブラウザのテスト", "インタラクションの検証", 135 ],
    display: [ "ブラウザの表示", "ページの設計", 164 ],
    cpp: [ "C++ templates", "Generic programming", 210 ],
    sharp: [ "C# patterns", "C# examples", 238 ],
    c: [ "C pointers", "C memory in C", 254 ],
    latency: [ "Reducing database latency", "Index tuning for slow queries", 307 ],
    # 구문·버전 회귀(#1369). 기존 질의의 벡터 목록을 바꾸지 않도록 임베딩을 두지 않는다.
    rails8: [ "Rails 8 출시", "새 기능 정리", nil ],
    steps: [ "코너센스의 8단계", "Rails 앱 운영 팁", nil, [ "rails" ] ],
    ruby40: [ "Ruby 4.0.1 Released", "패치 릴리스", nil ],
    ruby34: [ "Ruby 3.4.0 Released", "이전 버전", nil ],
    claude: [ "Claude Code 실전", "에이전트 코딩", nil, [ "claude_code" ] ],
    audit: [ "AI Code Audits", "보안 감사", nil, [ "claude" ] ]
  }.freeze

  # 질의, 각도, 정답 전체, 특히 구분해야 할 오답
  CASES = [
    [ "Solid Cable", 0, %i[cable], %i[objects queue] ],
    [ "SolidCable", 1, %i[cable], %i[objects queue] ],
    [ "성능", 63, %i[speed tuning], %i[rails] ],
    [ "Rails 성능 개선", 66, %i[speed tuning], %i[rails] ],
    [ "ブラウザ インタラクション", 139, %i[browser], %i[display] ],
    [ "C++", 212, %i[cpp], %i[sharp c] ],
    [ "데이터베이스 응답 시간을 줄이려면?", 310, %i[latency], %i[rails] ],
    [ "Rails 8", 95, %i[rails8], %i[steps] ],
    [ "Ruby 4.0", 95, %i[ruby40], %i[ruby34] ],
    [ "Claude Code", 95, %i[claude], %i[audit] ]
  ].freeze

  def vector(degrees)
    angle = degrees * Math::PI / 180
    [ Math.cos(angle), Math.sin(angle) ].fill(0.0, 2...Articles::HybridSearch::EMBED_DIMENSIONS)
  end

  def seed_corpus
    Article.kept.update_all(deleted_at: Time.current)
    @keys = {}
    CORPUS.each_with_index do |(key, (title, body, degrees, tags)), index|
      url = "https://example.com/#{key}"
      date = Time.utc(2026, 1, 1) + index.days
      id = Article.insert!({ title:, title_ko: title, body:, slug: "quality-#{key}", url:, origin_url: url,
                             created_at: date, published_at: date, embedding: degrees && vector(degrees) }).rows.first.first
      @keys[id] = key
      article = Article.find(id)
      # 제목과 태그가 모두 맞아도 검색 후보에는 한 번만 들어가며, 후속 태그 가중치 평가(#1360)용 고정 데이터다.
      article.tags << ActsAsTaggableOn::Tag.find_or_create_by!(name: "Solid Cable") if key == :cable
      Array(tags).each { |name| article.tags << ActsAsTaggableOn::Tag.find_or_create_by!(name:) }
      article.update_pg_search_document
    end
    # schema.rb에는 운영의 tsvector 갱신 트리거가 없다.
    PgSearch::Document.where(searchable_type: "Article", searchable_id: @keys.keys)
                      .update_all("tsvector_content_tsearch = to_tsvector('korean', content)")
  end

  def dcg(results, relevant)
    results.first(10).each_with_index.sum do |key, index|
      relevant.include?(key) ? 1.0 / Math.log2(index + 2) : 0.0
    end
  end

  def scores(results, relevant)
    hits = ->(k) { (results.first(k) & relevant).size }
    [ "#{hits.call(5)}/#{relevant.size}", format("%.3f", hits.call(50).fdiv(relevant.size)),
      format("%.3f", hits.call(10).fdiv(10)), format("%.3f", dcg(results, relevant) / dcg(relevant, relevant)) ]
  end

  def rankings(query, degrees)
    embed = lambda do |term, model:, dimensions:|
      assert_equal query, term
      assert_equal Articles::HybridSearch::EMBED_MODEL, model
      assert_equal Articles::HybridSearch::EMBED_DIMENSIONS, dimensions
      raise StandardError, "offline" unless degrees

      RubyLLM::Embedding.new(vectors: vector(degrees), model:)
    end
    # 실제 목록 쿼리에서 개념 일치 수를 함께 읽고 임계값을 통과한 벡터 후보도 기록한다.
    neighbors = Articles::HybridSearch.method(:neighbors)
    calls = []
    capture = ->(**options) { neighbors.call(**options).tap { |found| calls << found.semantic_ids } }
    rows = Rails.stub(:cache, ActiveSupport::Cache::NullStore.new) do
      RubyLLM.stub(:embed, embed) do
        Articles::HybridSearch.stub(:neighbors, capture) do
          Articles::Query.index_html(query).except(:includes).pluck(:id, "search_hits.matched")
        end
      end
    end

    assert_equal 1, calls.size
    size = Articles::Searchable.normalize_concepts(query)&.first&.size || 0
    full = rows.filter_map { |id, count| @keys.fetch(id) if count == size }
    partial = rows.filter_map { |id, count| @keys.fetch(id) if count.between?(1, size - 1) }
    vectors = calls.first.map { |id| @keys.fetch(id) }
    final = rows.map { |id, _| @keys.fetch(id) }

    assert_equal final.uniq, final
    assert_equal full + partial + (vectors - full - partial), final
    degrees ? assert_not_empty(vectors) : assert_empty(vectors)
    [ full, partial, vectors, final ]
  end

  def quality_report
    rows = CASES.flat_map do |query, degrees, relevant, excluded|
      [ degrees, nil ].map do |angle|
        stages = rankings(query, angle)
        lists = [ relevant, excluded, *stages ].map { |list| list.empty? ? "—" : list.join(", ") }
        [ query, angle ? "정상" : "장애", *lists, *scores(stages.last, relevant) ].join(" | ")
      end
    end
    <<~MARKDOWN
      # 기사 검색 품질 기준선

      - 고정 기사 #{CORPUS.size}개, PostgreSQL 한국어 사전(`textsearch_ko`, `ra-pg` 이미지 기준), 각도 기반 합성 벡터, 테스트 후보 풀 #{Articles::HybridSearch::CANDIDATE_POOL}개. 운영 순위나 Gemini 품질을 추정하는 수치가 아니다.
      - 기사 키와 질의별 정답은 `test/support/article_search_quality.rb`에 있다. `cable`은 Solid Cable 내부 구조 기사, `objects`는 Solid Objects 기사에 대응한다. 각 질의의 정답은 해당 평가 범주(예: 한국어 성능 기사 2건, 자연어 의미 검색 대상 1건)만 포함하며 그 외는 비관련으로 둔다. 오답 열은 특히 구분할 사례다.
      - 각 목록은 왼쪽부터 1위다. `전체`는 질의의 모든 개념이 일치한 기사, `일부`는 일치 IDF 합이 질의 IDF 합의 절반·ln(5) 이상인 일부 개념 일치 기사(#1369), `벡터`는 유사도 필터 적용 후 후보이며, 최종 결과에서 전체·일부 일치와 겹치는 항목은 키워드 단계 위치를 유지한다. `Solid Cable`(0°)과 `latency`(307°), 자연어 질의(310°)와 `cable`(3°)은 각도 차 53°(cos≈0.602)로 코사인 임계값(`#{Articles::HybridSearch::COSINE_THRESHOLD}`) 바로 위의 경계 사례다.
      - 지표는 최종 결과의 `상위 5`(정답 수/전체 정답 수), `R@50`(상위 50개 정답 수/전체 정답 수; 고정 기사 #{CORPUS.size}개 환경에서는 최종 목록 전체 재현율과 같다), `P@10`(상위 10개 정답 수/10), `NDCG@10`(1위부터 정답에 1/log₂(순위+1)을 부여한 합을 이상적인 상위 10개 합으로 나눈 값)을 기록한다.
      - 정답이 1개인 질의가 많아 지표 열은 이산적으로 포화하므로, 실제 회귀 판별은 단계별 목록(`전체`·`일부`·`벡터`·`최종`)의 정확 일치를 함께 본다.

      `bin/rails test test/functions/articles/search_quality_test.rb`로 비교한다. 의도한 변화만 `ARTICLE_SEARCH_BASELINE_WRITE=1`로 재생성하고 diff를 검토한다.

      질의 | 임베딩 | 정답 | 오답 | 전체 | 일부 | 벡터 | 최종 | 상위 5 | R@50 | P@10 | NDCG@10
      --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | ---
      #{rows.join("\n")}
    MARKDOWN
  end
end
