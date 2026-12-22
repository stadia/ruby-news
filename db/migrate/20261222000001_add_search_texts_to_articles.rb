# typed: false
# frozen_string_literal: true

# ParadeDB 인덱스용 요약 평문. 중첩 JSONB는 경로를 지정해야만 검색되므로 평문 열로 색인한다.
class AddSearchTextsToArticles < ActiveRecord::Migration[8.1]
  # 긴 백필 동안 열 추가의 배타 잠금을 유지하지 않는다.
  disable_ddl_transaction!

  def up
    execute <<~SQL
      ALTER TABLE articles
        ADD COLUMN IF NOT EXISTS search_key_text text,
        ADD COLUMN IF NOT EXISTS search_detail_text text
    SQL

    # Article#search_summary_attributes와 같은 값이다.
    execute <<~SQL
      UPDATE articles AS a
      SET search_key_text = concat_ws(chr(31),
            (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(a.summary_key, '$[*]') AS v),
            (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(a.summary_key_ja, '$[*]') AS v)),
          search_detail_text = concat_ws(chr(31), a.summary_body, a.summary_body_ja,
            (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(a.summary_detail, '$.*') AS v),
            (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(a.summary_detail_ja, '$.*') AS v))
    SQL
  end

  def down
    remove_columns :articles, :search_key_text, :search_detail_text
  end
end
