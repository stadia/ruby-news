# typed: false
# frozen_string_literal: true

# 검색이 ParadeDB로 옮겨가 쓰지 않는 textsearch_ko 객체를 지운다. 검색 문서는 articles에서 만든
# 파생 데이터라 되돌리지 않는다. textsearch_ko를 쓰는 앱 프로세스가 모두 교체된 뒤에 적용한다.
# 과거 마이그레이션은 더 이상 이 객체를 만들지 않으므로, 옛 스키마가 남은 DB에서만 지울 것이 있다.
class RemoveTextsearchKoSearchObjects < ActiveRecord::Migration[8.1]
  def up
    drop_table :pg_search_documents, if_exists: true
    # 운영에는 ra_news 스키마로 옮기기 전의 함수가 public에도 남아 있다.
    execute <<~SQL
      DROP FUNCTION IF EXISTS
        ra_news.pg_search_documents_before_insert_update_row_tr(),
        public.pg_search_documents_before_insert_update_row_tr()
    SQL
    disable_extension "textsearch_ko"
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
