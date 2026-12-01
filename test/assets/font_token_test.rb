# frozen_string_literal: true

require "test_helper"

# DESIGN.md §11: 서비스는 --app-font-sans만 override해 글꼴을 바꾼다.
# Tailwind 테마 네임스페이스(--font-*)와 겹치지 않는 앱 전용 이름을 쓴다.
class FontTokenTest < ActiveSupport::TestCase
  include OklchContrast

  test "기본 :root에 --app-font-sans가 한국어 글꼴로 정의된다" do
    assert_equal '"Noto Sans KR", sans-serif', theme_tokens(:dark).fetch("--app-font-sans")
  end

  test "본문 글꼴은 토큰을 통해서만 지정된다" do
    site = Rails.root.join("app/assets/tailwind/site.css").read

    assert_match(/body \{[^}]*font-family: var\(--app-font-sans\);/m, site)
    refute_match(/font-family: "Noto Sans KR"/, site)
  end
end
