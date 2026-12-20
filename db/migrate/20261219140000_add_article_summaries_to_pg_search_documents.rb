# typed: false
# frozen_string_literal: true

class AddArticleSummariesToPgSearchDocuments < ActiveRecord::Migration[8.1]
  # UPDATE 때 기존 tsvector 트리거도 실행된다. 긴 백필 동안 열 추가의 배타 잠금을 유지하지 않는다.
  disable_ddl_transaction!

  def up
    execute <<~SQL
      ALTER TABLE pg_search_documents
        ADD COLUMN IF NOT EXISTS search_key_text text,
        ADD COLUMN IF NOT EXISTS search_detail_text text
    SQL

    # 색인 재구축 없이 기존 Article 문서만 채운다. 검색에 쓰던 식 그대로 원문 개행을 보존한다.
    execute <<~SQL
      UPDATE pg_search_documents AS d
      SET search_key_text = concat_ws(chr(31),
            (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(a.summary_key, '$[*]') AS v),
            (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(a.summary_key_ja, '$[*]') AS v)),
          search_detail_text = concat_ws(chr(31), a.summary_body, a.summary_body_ja,
            (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(a.summary_detail, '$.*') AS v),
            (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(a.summary_detail_ja, '$.*') AS v))
      FROM articles AS a
      WHERE d.searchable_type = 'Article' AND d.searchable_id = a.id
    SQL
  end

  def down
    remove_columns :pg_search_documents, :search_key_text, :search_detail_text
  end
end
