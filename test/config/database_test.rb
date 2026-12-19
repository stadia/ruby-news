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
    assert_equal "postgres://db.example:5432/ra-news_production_cache", cache.fetch("url")
    assert_equal "db/cache_migrate", cache.fetch("migrations_paths")
    assert_nil cache["schema_search_path"], "primary 전용 ra_news 스키마를 상속하면 안 된다"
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
