class IndexFoldedSearchContent < ActiveRecord::Migration[8.1]
  disable_ddl_transaction!

  # 원문 gin_bigm_ops는 ILIKE를 지원하지 않는다. 영문 부분 검색에 lower(content) LIKE를 쓴다.
  def up
    execute <<~SQL
      CREATE INDEX CONCURRENTLY index_pg_search_documents_on_lower_content_bigm
        ON pg_search_documents USING gin (lower(content) gin_bigm_ops)
        WHERE searchable_type = 'Article'
    SQL
  end

  def down
    remove_index :pg_search_documents, name: :index_pg_search_documents_on_lower_content_bigm, algorithm: :concurrently
  end
end
