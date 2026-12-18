# frozen_string_literal: true

require "test_helper"

class DatabaseConfigTest < ActiveSupport::TestCase
  test "PostgreSQL JIT를 꺼 다단어 검색이 컴파일에 수 초를 쓰지 않게 한다" do
    # 운영 다단어 검색에서 JIT 컴파일만 2.5초가 걸렸다(#1371).
    assert_equal "off", ActiveRecord::Base.connection.select_value("SHOW jit")
  end
end
