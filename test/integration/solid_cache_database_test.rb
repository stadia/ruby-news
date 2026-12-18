# frozen_string_literal: true

require "test_helper"

# 운영 세션까지 담는 Solid Cache가 SQLite가 아니라 PostgreSQL 별도 DB에 읽고 쓰는지 확인한다.
class SolidCacheDatabaseTest < ActiveSupport::TestCase
  test "Solid Cache는 PostgreSQL 캐시 DB에 쓰고 읽는다" do
    store = ActiveSupport::Cache.lookup_store(:solid_cache_store)
    key = "solid-cache-database-test/#{SecureRandom.hex(8)}"

    assert_equal "PostgreSQL", SolidCache::Record.connection_db_config.adapter_class::ADAPTER_NAME
    assert store.write(key, { "user_id" => 1 })
    assert_equal({ "user_id" => 1 }, store.read(key))
  ensure
    store&.delete(key)
  end
end
