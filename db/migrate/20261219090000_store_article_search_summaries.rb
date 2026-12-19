# typed: false
# frozen_string_literal: true

class StoreArticleSearchSummaries < ActiveRecord::Migration[8.1]
  def up
    # 생성식에는 서브쿼리를 쓸 수 없다. concat_ws의 가변 인자는 모두 text이며
    # 시간대나 로케일에 따라 달라지는 타입 변환은 하지 않는다.
    execute <<~SQL
      CREATE FUNCTION ra_news.search_summary_text(ko jsonb, ja jsonb, items jsonpath, body_ko text, body_ja text)
      RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
        SELECT concat_ws(chr(31), body_ko, body_ja,
          (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(ko, items) AS v),
          (SELECT string_agg(v #>> '{}', chr(31)) FROM jsonb_path_query(ja, items) AS v))
      $$
    SQL

    # 두 저장 열을 한 번의 테이블 재작성으로 기존 기사까지 채운다.
    execute <<~SQL
      ALTER TABLE ra_news.articles
        ADD COLUMN search_key_text text GENERATED ALWAYS AS (
          ra_news.search_summary_text(summary_key, summary_key_ja, '$[*]', NULL, NULL)
        ) STORED,
        ADD COLUMN search_detail_text text GENERATED ALWAYS AS (
          ra_news.search_summary_text(summary_detail, summary_detail_ja, '$.*', summary_body, summary_body_ja)
        ) STORED
    SQL
  end

  def down
    remove_columns :articles, :search_key_text, :search_detail_text
    execute "DROP FUNCTION ra_news.search_summary_text(jsonb, jsonb, jsonpath, text, text)"
  end
end
