# frozen_string_literal: true

require "test_helper"

class Articles::HybridSearchTest < ActiveSupport::TestCase
  EmbedResult = Struct.new(:vectors)

  setup do
    # Ensure pg_search_document tsvector is populated for FTS tests
    ActiveRecord::Base.connection.execute(
      "UPDATE pg_search_documents SET tsvector_content_tsearch = " \
      "to_tsvector('english', coalesce(content, '')) WHERE searchable_type = 'Article'"
    )
    # Use a real memory cache so embedding cache tests work (test env uses :null_store)
    @_original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
  end

  teardown do
    Rails.cache = @_original_cache
  end

  def stub_embed(vector)
    RubyLLM.stub(:embed, EmbedResult.new(vector)) { yield }
  end

  test "blank query returns empty array" do
    assert_equal [], Articles::HybridSearch.run(query: "")
    assert_equal [], Articles::HybridSearch.run(query: "   ")
  end

  test "falls back to FTS-only ids when embedding fails" do
    RubyLLM.stub(:embed, ->(*) { raise StandardError, "api down" }) do
      ids = Articles::HybridSearch.run(query: "Ruby")

      assert_includes ids, articles(:ruby_article).id
    end
  end

  test "returns FTS matches when embedding succeeds but no article embeddings exist" do
    Rails.cache.clear
    stub_embed(Array.new(Articles::HybridSearch::EMBED_DIMENSIONS, 0.0).tap { |v| v[0] = 1.0 }) do
      ids = Articles::HybridSearch.run(query: "Ruby")

      assert_includes ids, articles(:ruby_article).id
    end
  end

  test "vector-matched article surfaces via embedding similarity" do
    Rails.cache.clear
    target = articles(:ruby_article)
    qvec = Array.new(Articles::HybridSearch::EMBED_DIMENSIONS, 0.0)
    qvec[0] = 1.0
    target.update_column(:embedding, qvec)

    stub_embed(qvec) do
      ids = Articles::HybridSearch.run(query: "zzznontextmatch")

      assert_includes ids, target.id
    end
  end

  test "caches the query embedding across calls" do
    Rails.cache.clear
    calls = 0
    embed = lambda do |*|
      calls += 1
      EmbedResult.new(Array.new(Articles::HybridSearch::EMBED_DIMENSIONS, 0.0).tap { |v| v[0] = 1.0 })
    end
    RubyLLM.stub(:embed, embed) do
      Articles::HybridSearch.run(query: "CacheTerm")
      Articles::HybridSearch.run(query: "CacheTerm")
    end

    assert_equal 1, calls
  end

  test "excludes vector-only candidate below cosine threshold while keeping aligned one" do
    Rails.cache.clear
    qvec = Array.new(Articles::HybridSearch::EMBED_DIMENSIONS, 0.0)
    qvec[0] = 1.0

    aligned = articles(:ruby_article)
    aligned.update_column(:embedding, qvec)

    orthogonal_vec = Array.new(Articles::HybridSearch::EMBED_DIMENSIONS, 0.0)
    orthogonal_vec[1] = 1.0
    orthogonal = articles(:korean_content_article)
    orthogonal.update_column(:embedding, orthogonal_vec)

    # Query term does not FTS-match either article, so survival depends on cosine threshold.
    stub_embed(qvec) do
      ids = Articles::HybridSearch.run(query: "zzznontextmatch")

      assert_includes ids, aligned.id
      assert_not_includes ids, orthogonal.id
    end
  end

  test "mmr reranking path returns aligned article without error" do
    Rails.cache.clear
    qvec = Array.new(Articles::HybridSearch::EMBED_DIMENSIONS, 0.0)
    qvec[0] = 1.0

    target = articles(:ruby_article)
    target.update_column(:embedding, qvec)

    stub_embed(qvec) do
      ids = Articles::HybridSearch.run(query: "Ruby", mmr: true)

      assert_includes ids, target.id
    end
  end

  test "neighbors는 한 번의 HNSW 조회로 최근접 순위와 임계값 안의 의미 후보를 함께 돌려주고 임베딩 장애를 보고한다" do
    Rails.cache.clear
    Article.update_all(embedding: nil)
    qvec = Array.new(Articles::HybridSearch::EMBED_DIMENSIONS, 0.0)
    qvec[0] = 1.0
    near_vec = Array.new(Articles::HybridSearch::EMBED_DIMENSIONS, 0.0)
    near_vec[0] = 0.8
    near_vec[1] = 0.6
    far_vec = Array.new(Articles::HybridSearch::EMBED_DIMENSIONS, 0.0)
    far_vec[1] = 1.0

    exact = articles(:ruby_article)
    near = articles(:korean_content_article)
    far = articles(:similar_article)
    discarded = articles(:site_only_article)
    unconfirmed = articles(:youtube_ruby_talk)
    exact.update_columns(embedding: qvec, title_ko: "공개", deleted_at: nil)
    near.update_columns(embedding: near_vec, title_ko: "공개", deleted_at: nil)
    far.update_columns(embedding: far_vec, title_ko: "공개", deleted_at: nil)
    discarded.update_columns(embedding: qvec, title_ko: "공개", deleted_at: Time.current)
    unconfirmed.update_columns(embedding: qvec, title_ko: nil, deleted_at: nil)

    calls = 0
    counting = ->(*, **) { calls += 1; RubyLLM::Embedding.new(vectors: qvec, model: Articles::HybridSearch::EMBED_MODEL) }
    RubyLLM.stub(:embed, counting) do
      neighbors = Articles::HybridSearch.neighbors(query: "semanticprobe")

      # 임계값 밖의 far도 키워드 단계 동점 보정용 순위에는 남는다(#1369).
      assert_equal [ exact.id, near.id ], neighbors.semantic_ids
      assert_equal [ exact.id, near.id, far.id ], neighbors.ranked_ids
    end
    assert_equal 1, calls

    # 풀 상한 검증: CANDIDATE_POOL + 2건이 임계값을 통과해도 CANDIDATE_POOL건만 반환한다.
    Rails.cache.clear
    pool = Articles::HybridSearch::CANDIDATE_POOL
    now = Time.current
    Article.insert_all!(Array.new(pool + 2) do |i|
      url = "https://semantic-pool.example/#{i}"
      { title: "Sem #{i}", title_ko: "의미 #{i}", url:, origin_url: url, host: "semantic-pool.example",
        slug: "semantic-pool-#{i}", published_at: now, user_id: exact.user_id, created_at: now, updated_at: now, embedding: qvec }
    end)

    stub_embed(qvec) do
      assert_equal pool, Articles::HybridSearch.neighbors(query: "semanticpoolprobe").semantic_ids.size
    end

    # 임베딩 실패 시 빈 배열을 반환하고 Rails.error.report로 보고한다.
    Rails.cache.clear
    reported = []
    Rails.error.stub(:report, ->(error, **opts) { reported << [ error.class, opts[:handled] ] }) do
      RubyLLM.stub(:embed, ->(*) { raise StandardError, "quota exceeded" }) do
        failed = Articles::HybridSearch.neighbors(query: "semanticfailprobe")

        assert_equal Articles::HybridSearch::Neighbors.new(ranked_ids: [], semantic_ids: []), failed
        assert failed.ranked_ids.frozen? && failed.semantic_ids.frozen?
      end
    end

    assert_equal [ [ StandardError, true ] ], reported
  end
end
