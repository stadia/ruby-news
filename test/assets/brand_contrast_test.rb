# frozen_string_literal: true
# rbs_inline: enabled

require "test_helper"

# DESIGN.md §9·§11의 대비 기준으로 기본 라이트·다크 테마와 서비스 override를 검사한다.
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
    [ "text-accent-text on bg-surface", "--semantic-accent-text", "--color-bg-secondary", TEXT ],
    [ "text-accent-text-hover on bg-app", "--semantic-accent-text-hover", "--color-bg-primary", TEXT ],
    [ "text-accent-text-hover on bg-surface-elevated", "--semantic-accent-text-hover", "--color-bg-elevated", TEXT ],
    [ "text-accent-text-hover on bg-surface", "--semantic-accent-text-hover", "--color-bg-secondary", TEXT ],
    [ "text-link on bg-app", "--semantic-link", "--color-bg-primary", TEXT ],
    [ "text-link on bg-surface-elevated", "--semantic-link", "--color-bg-elevated", TEXT ],
    [ "text-link on bg-surface", "--semantic-link", "--color-bg-secondary", TEXT ],
    [ "text-link-hover on bg-app", "--semantic-link-hover", "--color-bg-primary", TEXT ],
    [ "text-link-hover on bg-surface-elevated", "--semantic-link-hover", "--color-bg-elevated", TEXT ],
    [ "text-link-hover on bg-surface", "--semantic-link-hover", "--color-bg-secondary", TEXT ],
    [ "ring-brand on bg-app (포커스 링)", "--semantic-brand", "--color-bg-primary", NON_TEXT ],
    [ "border-brand on bg-surface-elevated (AI 요약 테두리)", "--semantic-brand", "--color-bg-elevated", NON_TEXT ]
  ].freeze

  SURFACE_TEXT_PAIRS = [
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

  # 서비스가 config/spa/tokens.css로 브랜드 primitive·semantic을 덮어쓰면 같은 쌍을 다시 검증한다.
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
    css = <<~CSS
      :root {
        --brand-primary: oklch(0.5 0.1 20);
        --neutral-900: oklch(0.9 0 0);
        --semantic-danger-solid: oklch(0.5 0.1 20);
        --semantic-brand-hover: oklch(0.5 0.1 20);
        --semantic-accent-hover: oklch(0.5 0.1 20);
      }
    CSS

    assert_equal [ "--brand-primary" ], brand_overrides(css, :dark).keys
  end

  test "계약된 브랜드 semantic 토큰 7종을 모두 override할 수 있다" do
    expected_keys = %w[
      --semantic-brand
      --semantic-link
      --semantic-link-hover
      --semantic-accent-text
      --semantic-accent-text-hover
      --semantic-brand-solid
      --semantic-brand-solid-hover
    ]
    css = ":root { #{expected_keys.map { |name| "#{name}: var(--brand-primary);" }.join(' ')} }"

    assert_equal expected_keys, brand_overrides(css, :dark).keys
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

  test "bg-surface에서 대비가 낮은 semantic override도 검증에서 걸린다" do
    css = ".theme-light, .light { --semantic-link: oklch(0.55 0 0); }"
    values = theme_tokens(:light).merge(brand_overrides(css, :light))
    fg = srgb(oklch_token(values, "--semantic-link"))

    assert_operator contrast(fg, srgb(oklch_token(values, "--color-bg-primary"))), :>=, TEXT
    assert_operator contrast(fg, srgb(oklch_token(values, "--color-bg-secondary"))), :<, TEXT
    assert_includes PAIRS.map { |_, token, bg, _| [ token, bg ] }, [ "--semantic-link", "--color-bg-secondary" ]
  end

  test "다크 전용 semantic override는 다크 대비를 바꾸고 라이트 대비는 유지한다" do
    css = <<~CSS
      :root:not(.theme-light, .light) {
        --semantic-link-hover: oklch(0.82 0.12 150);
      }
    CSS

    dark_values = theme_tokens(:dark).merge(brand_overrides(css, :dark))
    light_values = theme_tokens(:light).merge(brand_overrides(css, :light))
    dark_ratio = contrast(srgb(oklch_token(dark_values, "--semantic-link-hover")), srgb(oklch_token(dark_values, "--color-bg-secondary")))
    light_ratio = contrast(srgb(oklch_token(light_values, "--semantic-link-hover")), srgb(oklch_token(light_values, "--color-bg-secondary")))

    assert_operator dark_ratio, :>=, TEXT
    assert_operator light_ratio, :>=, TEXT
    assert_equal theme_tokens(:light)["--semantic-link-hover"], light_values["--semantic-link-hover"]
  end

  test "중복 선언은 CSS 선택자 명시도와 선언 순서를 함께 반영한다" do
    css = <<~CSS
      /* 앞선 높은 명시도 선언이 뒤의 :root보다 우선한다 */
      :root:not(.theme-light, .light) { --semantic-brand-solid: oklch(0.9 0 0); }
      :root { --semantic-brand-solid: var(--brand-primary-dark); }
      :root { --semantic-link: var(--brand-primary-light); }
      :root { --semantic-link: var(--brand-primary-hover); }
    CSS

    dark_overrides = brand_overrides(css, :dark)
    light_overrides = brand_overrides(css, :light)

    assert_equal "oklch(0.9 0 0)", dark_overrides["--semantic-brand-solid"]
    assert_equal "var(--brand-primary-dark)", light_overrides["--semantic-brand-solid"]
    assert_equal "var(--brand-primary-hover)", dark_overrides["--semantic-link"]

    dark_values = theme_tokens(:dark).merge(dark_overrides)

    assert_operator contrast(srgb(WHITE), srgb(oklch_token(dark_values, "--semantic-brand-solid"))), :<, TEXT
  end

  test "@charset, @import, @font-face 뒤의 라이트 전용 override가 다크로 누수되지 않는다" do
    import_then_light = <<~CSS
      @charset "UTF-8";
      @import url("https://fonts.googleapis.com/css2?family=Noto+Sans+KR");
      .theme-light, .light { --semantic-link: oklch(0.3 0 0); }
    CSS
    with_font_face = <<~CSS
      @font-face { font-family: "Custom"; src: url("/fonts/custom.woff2"); }
      .theme-light, .light { --semantic-link: oklch(0.3 0 0); }
    CSS

    [ import_then_light, with_font_face ].each do |css|
      assert_nil brand_overrides(css, :dark)["--semantic-link"]
      assert_equal "oklch(0.3 0 0)", brand_overrides(css, :light)["--semantic-link"]
    end
  end

  test "대칭 부정 선택자와 유효한 루트 테마 변형 선택자를 정확히 판별한다" do
    css = <<~CSS
      :root:not(.theme-dark, .dark) { --semantic-link: oklch(0.35 0 0); }
      html:root.theme-light { --semantic-accent-text: oklch(0.36 0 0); }
      :is(.theme-light, .light) { --semantic-brand: oklch(0.37 0 0); }
      .theme-dark, .dark { --semantic-link-hover: oklch(0.85 0 0); }
    CSS

    dark = brand_overrides(css, :dark)
    light = brand_overrides(css, :light)

    assert_equal({ "--semantic-link-hover" => "oklch(0.85 0 0)" }, dark)
    assert_equal(
      {
        "--semantic-link" => "oklch(0.35 0 0)",
        "--semantic-accent-text" => "oklch(0.36 0 0)",
        "--semantic-brand" => "oklch(0.37 0 0)"
      },
      light
    )
  end

  test "중첩 블록(@layer, @media, CSS Nesting)과 오타 선택자는 거부한다" do
    assert_raises(ArgumentError) { brand_overrides("@layer base { :root { --brand-primary: oklch(0.5 0.1 20); } }", :dark) }
    assert_raises(ArgumentError) { brand_overrides("@media (prefers-color-scheme: dark) { :root { --brand-primary: oklch(0.5 0.1 20); } }", :dark) }
    assert_raises(ArgumentError) { brand_overrides(":root { --brand-primary: oklch(0.5 0.1 20); &.theme-light { --semantic-link: oklch(0.3 0 0); } }", :light) }
    assert_raises(ArgumentError) { brand_overrides(".light-theme { --semantic-link: oklch(0.3 0 0); }", :light) }
  end

  test "brand_overrides는 알 수 없는 테마 인자를 거부한다" do
    assert_raises(KeyError) { brand_overrides(":root { --brand-primary: oklch(0.5 0.1 20); }", :drak) }
    assert_raises(KeyError) { brand_overrides(":root { --brand-primary: oklch(0.5 0.1 20); }", "light") }
  end
end
