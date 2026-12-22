# typed: false
# frozen_string_literal: true

# ParadeDB 전문 검색(BM25). 서버의 shared_preload_libraries에 pg_search가 있어야 한다.
class EnablePgSearch < ActiveRecord::Migration[8.1]
  def up
    enable_extension "pg_search"
  end

  def down
    disable_extension "pg_search"
  end
end
