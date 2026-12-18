class RemoveContentBigmIndex < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  # 부분 일치는 모두 lower(content) LIKE로 옮겼다. 원문 인덱스(운영 86MB)는 planner가 고르지 않아
  # 가나 검색도 순차 스캔(약 480ms)이었다. 기사 저장마다 갱신되는 GIN 인덱스 하나를 줄인다.
  def up
    execute "DROP INDEX CONCURRENTLY IF EXISTS index_pg_search_documents_on_content_bigm"
  end

  def down
    # 중단된 CONCURRENTLY 생성은 INVALID 인덱스를 남기고 IF NOT EXISTS는 그것을 건너뛴다. 유효한 인덱스는 둔다.
    invalid = select_value(<<~SQL)
      SELECT 1 FROM pg_index
      WHERE indexrelid = to_regclass('index_pg_search_documents_on_content_bigm') AND NOT indisvalid
    SQL
    execute "DROP INDEX CONCURRENTLY IF EXISTS index_pg_search_documents_on_content_bigm" if invalid

    execute <<~SQL
      CREATE INDEX CONCURRENTLY IF NOT EXISTS index_pg_search_documents_on_content_bigm
        ON pg_search_documents USING gin (content gin_bigm_ops)
    SQL
  end
end
