# frozen_string_literal: true

require "test_helper"

class SearchLegacyObjectsTest < ActiveSupport::TestCase
  test "textsearch_ko와 옛 검색 문서 테이블이 없다" do
    connection = ActiveRecord::Base.connection

    assert_not connection.extension_enabled?("textsearch_ko")
    assert_not connection.table_exists?("pg_search_documents")
  end
end
