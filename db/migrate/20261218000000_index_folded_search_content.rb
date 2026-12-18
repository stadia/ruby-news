class IndexFoldedSearchContent < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  # 원문 gin_bigm_ops는 ILIKE를 지원하지 않는다. 영문 부분 검색에 lower(content) LIKE를 쓴다.
  # 컨테이너 기동 중 재실행이나 배포 전 수동 선행 생성에 안전하도록 IF NOT EXISTS / IF EXISTS를 사용한다.
  def up
    # 중단된 CONCURRENTLY 생성은 INVALID 인덱스를 남기고 IF NOT EXISTS는 그것을 건너뛴다. 유효한 선행 생성분은 둔다.
    invalid = select_value(<<~SQL)
      SELECT 1 FROM pg_index
      WHERE indexrelid = to_regclass('index_pg_search_documents_on_lower_content_bigm') AND NOT indisvalid
    SQL
    execute "DROP INDEX CONCURRENTLY IF EXISTS index_pg_search_documents_on_lower_content_bigm" if invalid

    execute <<~SQL
      CREATE INDEX CONCURRENTLY IF NOT EXISTS index_pg_search_documents_on_lower_content_bigm
        ON pg_search_documents USING gin (lower(content) gin_bigm_ops)
        WHERE searchable_type = 'Article'
    SQL
  end

  def down
    execute <<~SQL
      DROP INDEX CONCURRENTLY IF EXISTS index_pg_search_documents_on_lower_content_bigm
    SQL
  end
end
