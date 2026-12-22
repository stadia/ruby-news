# typed: false
# frozen_string_literal: true

# 검색이 ParadeDB로 옮겨가 쓰지 않는 textsearch_ko 객체를 지운다. 검색 문서는 articles에서 만든
# 파생 데이터라 되돌리지 않는다. textsearch_ko를 쓰는 앱 프로세스가 모두 교체된 뒤에 적용한다.
class RemoveTextsearchKoSearchObjects < ActiveRecord::Migration[8.1]
  def up
    drop_table :pg_search_documents
    execute "DROP FUNCTION IF EXISTS pg_search_documents_before_insert_update_row_tr()"
    disable_extension "textsearch_ko"
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
