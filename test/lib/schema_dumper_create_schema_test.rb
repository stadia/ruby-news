# frozen_string_literal: true

require "test_helper"

# config/initializers/schema_dumper_create_schema.rb가 덤프의 create_schema에
# if_not_exists: true를 붙이고, Rails 덤프 형식이 바뀌면 조용히 넘어가지 않는지 고정.
class SchemaDumperCreateSchemaTest < ActiveSupport::TestCase
  test "덤프의 create_schema에 if_not_exists: true를 붙인다" do
    stream = StringIO.new
    ActiveRecord::SchemaDumper.dump(ActiveRecord::Base.connection_pool, stream)

    assert_includes stream.string, %(create_schema "ra_news", if_not_exists: true)
  end

  test "pg_search 확장은 스키마 접두사 없이 덤프한다" do
    stream = StringIO.new
    ActiveRecord::SchemaDumper.dump(ActiveRecord::Base.connection_pool, stream)

    assert_includes stream.string, %(enable_extension "pg_search")
    assert_not_includes stream.string, "paradedb.pg_search"
  end

  test "create_schema 덤프 형식이 바뀌어 옵션을 붙이지 못하면 예외를 낸다" do
    dumper = Class.new do
      def schemas(stream) = stream.puts(%(  create_schema("ra_news")))
      prepend IdempotentCreateSchemaDump
    end

    error = assert_raises(RuntimeError) { dumper.new.send(:schemas, StringIO.new) }
    assert_includes error.message, "create_schema"
  end

  test "extensions 패치는 paradedb.pg_search 접두사만 제거하고 다른 확장은 유지한다" do
    dumper = Class.new do
      def extensions(stream)
        stream.puts(%(  enable_extension "plpgsql"))
        stream.puts(%(  enable_extension "paradedb.pg_search"))
        stream.puts(%(  enable_extension "pg_bigm"))
      end
      prepend IdempotentCreateSchemaDump
    end

    stream = StringIO.new
    dumper.new.send(:extensions, stream)

    assert_includes stream.string, %(  enable_extension "plpgsql")
    assert_includes stream.string, %(  enable_extension "pg_search")
    assert_includes stream.string, %(  enable_extension "pg_bigm")
    assert_not_includes stream.string, "paradedb.pg_search"
  end

  test "extensions 덤프 형식이 바뀌어 pg_search 접두사를 제거하지 못하면 예외를 낸다" do
    dumper = Class.new do
      def extensions(stream) = stream.puts(%(  enable_extension("paradedb.pg_search")))
      prepend IdempotentCreateSchemaDump
    end

    error = assert_raises(RuntimeError) { dumper.new.send(:extensions, StringIO.new) }
    assert_includes error.message, "pg_search"
  end
end
