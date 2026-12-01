# frozen_string_literal: true

require "test_helper"

# DESIGN.md §11: 서비스는 --app-font-sans만 override해 글꼴을 바꾼다.
# Tailwind 테마 네임스페이스(--font-*)와 겹치지 않는 앱 전용 이름을 쓴다.
class FontTokenTest < ActiveSupport::TestCase
  include OklchContrast

  test "기본 :root에 --app-font-sans가 비어 있지 않은 값으로 정의된다" do
    base = TOKENS_PATH.read[BLOCKS.fetch(:base), 1]

    assert_match(/--app-font-sans:\s*[^\s;}][^;}]*;/, base.to_s)
  end

  test "본문 글꼴은 토큰을 통해서만 지정된다" do
    site = Rails.root.join("app/assets/tailwind/site.css").read

    assert_match(/body \{[^}]*font-family: var\(--app-font-sans\);/m, site)
  end

  test "앱 Tailwind CSS에서 Noto Sans KR을 font-family에 직접 지정하지 않는다" do
    Rails.root.glob("app/assets/tailwind/**/*.css").each do |path|
      refute_match(/\bfont-family\s*:[^;}]*\bNoto Sans KR\b/i, path.read, path.to_s)
    end
  end
end
