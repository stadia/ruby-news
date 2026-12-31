# frozen_string_literal: true
# rbs_inline: enabled

require "test_helper"

# DESIGN.md §9·§11의 대비 기준으로 기본 라이트·다크 테마를 검사한다.
# 서비스별 override 파일을 실제로 읽어 검증하는 작업은 SPA 1단계 범위다.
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
    [ "text-accent-text-hover on bg-app", "--semantic-accent-text-hover", "--color-bg-primary", TEXT ],
    [ "text-accent-text-hover on bg-surface-elevated", "--semantic-accent-text-hover", "--color-bg-elevated", TEXT ],
    [ "text-link on bg-app", "--semantic-link", "--color-bg-primary", TEXT ],
    [ "text-link on bg-surface-elevated", "--semantic-link", "--color-bg-elevated", TEXT ],
    [ "text-link-hover on bg-app", "--semantic-link-hover", "--color-bg-primary", TEXT ],
    [ "text-link-hover on bg-surface-elevated", "--semantic-link-hover", "--color-bg-elevated", TEXT ],
    [ "ring-brand on bg-app (포커스 링)", "--semantic-brand", "--color-bg-primary", NON_TEXT ],
    [ "border-brand on bg-surface-elevated (AI 요약 테두리)", "--semantic-brand", "--color-bg-elevated", NON_TEXT ]
  ].freeze

  SURFACE_TEXT_PAIRS = [
    [ "text-accent-text on bg-surface", "--semantic-accent-text", "--color-bg-secondary", TEXT ],
    [ "text-accent-text-hover on bg-surface", "--semantic-accent-text-hover", "--color-bg-secondary", TEXT ],
    [ "text-link on bg-surface", "--semantic-link", "--color-bg-secondary", TEXT ],
    [ "text-link-hover on bg-surface", "--semantic-link-hover", "--color-bg-secondary", TEXT ],
    [ "text-content on bg-surface", "--color-text-primary", "--color-bg-secondary", TEXT ],
    [ "text-content-secondary on bg-surface", "--color-text-secondary", "--color-bg-secondary", TEXT ],
    [ "text-content-muted on bg-surface", "--color-text-muted", "--color-bg-secondary", TEXT ]
  ].freeze

  %i[dark light].each do |theme|
    (PAIRS + SURFACE_TEXT_PAIRS).each do |label, foreground, background, minimum|
      test "#{theme}: #{label} 대비 #{minimum}:1 이상" do
        values = theme_tokens(theme)
        fg = foreground == :white ? srgb(WHITE) : srgb(oklch_token(values, foreground))
        bg = srgb(oklch_token(values, background))
        ratio = contrast(fg, bg)

        assert_operator ratio, :>=, minimum, "#{theme} #{label}: #{ratio.round(2)}"
      end
    end
  end

  OVERRIDE_PATH = Rails.root.join("config/spa/tokens.css")

  # 서비스가 config/spa/tokens.css로 브랜드 primitive를 덮어쓰면 같은 쌍을 다시 검증한다.
  %i[dark light].each do |theme|
    PAIRS.each do |label, foreground, background, minimum|
      test "#{theme}: override 적용 후 #{label} 대비 #{minimum}:1 이상" do
        skip "config/spa/tokens.css 없음(기본 토큰이 브랜드)" unless OVERRIDE_PATH.exist?

        values = theme_tokens(theme).merge(brand_overrides(OVERRIDE_PATH.read, theme))
        fg = foreground == :white ? srgb(WHITE) : srgb(oklch_token(values, foreground))
        ratio = contrast(fg, srgb(oklch_token(values, background)))

        assert_operator ratio, :>=, minimum, "override #{theme} #{label}: #{ratio.round(2)}"
      end
    end
  end

  test "대비가 낮은 브랜드 override는 검증에서 걸린다" do
    values = theme_tokens(:light).merge(brand_overrides(":root { --brand-primary-dark: oklch(0.800 0.137 150); }", :light))

    assert_operator contrast(srgb(WHITE), srgb(oklch_token(values, "--semantic-brand-solid"))), :<, 4.5
  end

  test "마지막 브랜드 선언에 세미콜론을 생략할 수 있다" do
    expected = { "--brand-primary" => "oklch(0.5 0.1 20)" }

    assert_equal expected, brand_overrides(":root { --brand-primary: oklch(0.5 0.1 20); }", :dark)
    assert_equal expected, brand_overrides(":root { --brand-primary: oklch(0.5 0.1 20) }", :dark)
  end

  test "계약 밖 토큰은 override로 바꿀 수 없다" do
    css = ":root { --brand-primary: oklch(0.5 0.1 20); --neutral-900: oklch(0.9 0 0); --semantic-danger-solid: oklch(0.5 0.1 20); }"

    assert_equal [ "--brand-primary" ], brand_overrides(css, :dark).keys
  end

  test "브랜드 semantic 매핑은 선언한 테마에만 적용한다" do
    css = <<~CSS
      :root { --brand-primary: oklch(0.5 0.1 20); }
      :root:not(.theme-light, .light) { --semantic-link-hover: var(--brand-primary-hover); }
      .theme-light, .light { --semantic-link-hover: var(--brand-primary-dark); }
    CSS

    assert_equal "var(--brand-primary-hover)", brand_overrides(css, :dark)["--semantic-link-hover"]
    assert_equal "var(--brand-primary-dark)", brand_overrides(css, :light)["--semantic-link-hover"]
    assert_equal "oklch(0.5 0.1 20)", brand_overrides(css, :light)["--brand-primary"]
  end

  test "테마를 가리지 않은 semantic override는 두 테마 모두에 적용한다" do
    css = ":root { --semantic-link: var(--brand-primary-light); }"

    %i[dark light].each { |theme| assert_equal [ "--semantic-link" ], brand_overrides(css, theme).keys }
  end
end
