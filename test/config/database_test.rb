# frozen_string_literal: true

require "test_helper"

class DatabaseConfigTest < ActiveSupport::TestCase
  test "PostgreSQL JIT를 꺼 다단어 검색이 컴파일에 수 초를 쓰지 않게 한다" do
    # 운영 다단어 검색에서 JIT 컴파일만 2.5초가 걸렸다(#1371).
    assert_equal "off", ActiveRecord::Base.connection.select_value("SHOW jit")
  end

  test "운영 Solid Cache는 primary와 같은 서버의 별도 PostgreSQL DB를 쓴다" do
    # 운영 세션까지 담는 캐시를 파드들이 함께 쓰는 SQLite 파일에서 꺼낸다(#1387).
    cache = production_database_config("postgres://db.example:5432").fetch("cache")

    assert_equal "postgresql", cache.fetch("adapter")
    assert_equal "postgres://db.example:5432/ruby-news_cache", cache.fetch("url")
    assert_equal "db/cache_migrate", cache.fetch("migrations_paths")
    assert_nil cache["schema_search_path"], "primary 전용 ra_news 스키마를 상속하면 안 된다"
  end

  test "Solid Queue 스키마는 1.7.x 배치 테이블을 포함한다" do
    # 2.0부터 필수다. 새 DB는 스키마로, 기존 DB는 db/queue_migrate의 add_batches_to_solid_queue로 맞춘다.
    schema = Rails.root.join("db/queue_schema.rb").read

    assert_includes schema, %(create_table "solid_queue_batches")
    assert_includes schema, %(create_table "solid_queue_batch_executions")
    assert_includes schema, %(name: "index_solid_queue_jobs_on_batch_id")
  end

  test "운영 Solid Cable은 primary와 같은 서버의 별도 PostgreSQL DB를 쓴다" do
    cable = production_database_config("postgres://db.example:5432").fetch("cable")

    assert_equal "postgresql", cable.fetch("adapter")
    assert_equal "postgres://db.example:5432/ruby-news_cable", cable.fetch("url")
    assert_equal "db/cable_migrate", cable.fetch("migrations_paths")
    assert_nil cable["schema_search_path"], "primary 전용 ra_news 스키마를 상속하면 안 된다"
  end

  test "Solid Cable 스키마는 젬 템플릿처럼 channel 인덱스를 두지 않는다" do
    # solid_cable의 remove_channel_index 마이그레이션이 지운 인덱스다. 조회는 channel_hash로 한다.
    schema = Rails.root.join("db/cable_schema.rb").read

    assert_includes schema, "index_solid_cable_messages_on_channel_hash"
    assert_not_includes schema, %(name: "index_solid_cable_messages_on_channel")
  end

  private

  def production_database_config(database_url)
    original = ENV.fetch("DATABASE_URL", nil)
    ENV["DATABASE_URL"] = database_url
    rendered = ERB.new(Rails.root.join("config/database.yml").read).result
    YAML.safe_load(rendered, aliases: true).fetch("production")
  ensure
    ENV["DATABASE_URL"] = original
  end
end
