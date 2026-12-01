# frozen_string_literal: true

require "test_helper"

# DESIGN.md §11 서비스별 테마 계약: 서비스가 브랜드 색 5단계를 override해도
# 아래 쌍은 라이트·다크 두 테마 모두에서 기준을 넘어야 한다.
# override 파일을 검증할 때도 같은 쌍과 기준을 쓴다.
class BrandContrastTest < ActiveSupport::TestCase
  include OklchContrast

  WHITE = [ 1.0, 0.0, 0.0 ].freeze # --color-brand-foreground (흰 글자, 테마 공통)
  TEXT = 4.5
  NON_TEXT = 3.0

  # [설명, 전경 토큰, 배경 토큰, 기준]
  PAIRS = [
    [ "흰 글자 on bg-brand-solid (원문 보기 버튼)", :white, "--semantic-brand-solid", TEXT ],
    [ "흰 글자 on bg-brand-solid-hover (원문 보기 hover)", :white, "--semantic-brand-solid-hover", TEXT ],
    [ "text-accent-text on bg-app", "--semantic-accent-text", "--color-bg-primary", TEXT ],
    [ "text-accent-text on bg-surface-elevated (AI 요약 라벨)", "--semantic-accent-text", "--color-bg-elevated", TEXT ],
    [ "text-link on bg-app", "--semantic-link", "--color-bg-primary", TEXT ],
    [ "text-link-hover on bg-app", "--semantic-link-hover", "--color-bg-primary", TEXT ],
    [ "ring-brand on bg-app (포커스 링)", "--semantic-brand", "--color-bg-primary", NON_TEXT ],
    [ "border-brand on bg-surface-elevated (AI 요약 테두리)", "--semantic-brand", "--color-bg-elevated", NON_TEXT ]
  ].freeze

  %i[dark light].each do |theme|
    PAIRS.each do |label, foreground, background, minimum|
      test "#{theme}: #{label} 대비 #{minimum}:1 이상" do
        values = theme_tokens(theme)
        fg = foreground == :white ? srgb(WHITE) : srgb(oklch_token(values, foreground))
        bg = srgb(oklch_token(values, background))
        ratio = contrast(fg, bg)

        assert_operator ratio, :>=, minimum, "#{theme} #{label}: #{ratio.round(2)}"
      end
    end
  end
end
