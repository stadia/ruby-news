# frozen_string_literal: true

require "test_helper"

class OklchContrastTest < ActiveSupport::TestCase
  include OklchContrast

  test "흰색과 검정을 sRGB로 변환하고 최대 대비를 계산한다" do
    white = srgb([ 1, 0, 0 ])
    black = srgb([ 0, 0, 0 ])

    white.first(3).each { |channel| assert_in_delta 1.0, channel, 0.0001 }
    black.first(3).each { |channel| assert_in_delta 0.0, channel, 0.0001 }
    assert_in_delta 21.0, contrast(white, black), 0.0001
  end

  test "OKLCH로 표현한 sRGB 적색을 변환한다" do
    red, green, blue = srgb([ 0.627955, 0.257683, 29.233885 ])

    assert_in_delta 1.0, red, 0.0001
    assert_in_delta 0.0, green, 0.0001
    assert_in_delta 0.0, blue, 0.0001
  end

  test "흰색과 sRGB #777777의 대비를 계산한다" do
    assert_in_delta 4.478, contrast(srgb([ 1, 0, 0 ]), [ 119.0 / 255 ] * 3), 0.001
  end

  test "합성하지 않은 반투명 전경과 배경을 거부한다" do
    white = srgb([ 1, 0, 0 ])
    translucent_black = srgb([ 0, 0, 0, 0.5 ])

    assert_raises(ArgumentError) { contrast(translucent_black, white) }
    assert_raises(ArgumentError) { contrast(white, translucent_black) }
  end

  test "순환하는 var() 토큰 참조를 거부한다" do
    values = {
      "--semantic-link" => "var(--semantic-link-hover)",
      "--semantic-link-hover" => "var(--semantic-link)"
    }

    error = assert_raises(ArgumentError) { oklch_token(values, "--semantic-link") }
    assert_includes error.message, "--semantic-link"
  end
end
