# frozen_string_literal: true
# rbs_inline: enabled

require "test_helper"

# 두 테마의 Lexxy 하이라이트 팔레트를 tokens.css에서 읽어 WCAG 대비를 잰다.
# 브라우저 검증과 별도로 팔레트·표면 매핑 및 Lexxy 업그레이드 계약을 빠르게 검증한다.
class HighlightPaletteTest < ActiveSupport::TestCase
  include OklchContrast

  TOKENS = Rails.root.join("app/assets/tailwind/tokens.css").read
  REMAP = TOKENS[/^html:root \{(.*?)^\}/m, 1]
  LEXXY_VARIABLES = Lexxy::Engine.root.join("app/assets/stylesheets/lexxy-variables.css").read
  HIGHLIGHT_NAME = /--highlight(?:-bg)?-\d+/
  SURFACES = %w[--color-bg-primary --color-bg-secondary].freeze
  MIN_CONTRAST = 4.5
  HIGHLIGHTS = (1..9).to_a.freeze

  test "두 테마에서 루트의 --highlight-*를 시맨틱 토큰으로 다시 정의한다" do
    remap = REMAP

    assert remap, "레이어 밖의 html:root 블록이 없다"
    HIGHLIGHTS.each do |n|
      assert_includes remap, "--highlight-#{n}: var(--semantic-highlight-#{n});"
      assert_includes remap, "--highlight-bg-#{n}: var(--semantic-highlight-bg-#{n});"
    end
  end

  test "Lexxy 원본과 테마 재정의의 하이라이트 이름 집합이 같다" do
    assert_equal highlight_names(LEXXY_VARIABLES).uniq.sort, highlight_names(REMAP).uniq.sort
  end

  test "Lexxy 하이라이트 정의 선택자는 root 하나뿐이다" do
    css = LEXXY_VARIABLES.gsub(%r{/\*.*?\*/}m, "")
    selectors = css.scan(/([^{}]+)\{([^{}]*)\}/).filter_map do |selector, declarations|
      selector.strip if highlight_names(declarations).any?
    end

    assert_equal [ ":root" ], selectors
  end

  test "밝은 테마 하이라이트 글자와 배경은 WCAG AA를 충족한다" do
    values = theme_tokens(:light, TOKENS)
    surfaces = SURFACES.map { |name| srgb(oklch_token(values, name)) }
    backgrounds = HIGHLIGHTS.flat_map do |n|
      *color, alpha = srgb(oklch_token(values, "--semantic-highlight-bg-#{n}"))
      surfaces.map { |surface| composite(color, alpha, surface) }
    end
    texts = HIGHLIGHTS.map { |n| srgb(oklch_token(values, "--semantic-highlight-#{n}")) }
    texts << srgb(oklch_token(values, "--color-text-primary"))

    texts.product(surfaces + backgrounds).each do |foreground, background|
      assert_operator contrast(foreground, background), :>=, MIN_CONTRAST
    end
  end

  test "관련 글 배지는 두 테마에서 elevated 표면과 4.5:1 이상을 유지한다" do
    %i[dark light].each do |theme|
      values = theme_tokens(theme, TOKENS)
      text = srgb(oklch_token(values, "--semantic-info-text"))
      bg = srgb(oklch_token(values, "--color-bg-elevated"))

      assert_operator contrast(text, bg), :>=, MIN_CONTRAST, theme.to_s
    end
  end

  test "어두운 테마의 하이라이트 글자는 본문 배경과 모든 배경색 하이라이트 위에서 4.5:1 이상이다" do
    surfaces = SURFACES.map { |name| srgb(token(name)) }
    backgrounds = HIGHLIGHTS.flat_map do |n|
      *color, alpha = srgb(token("--semantic-highlight-bg-#{n}"))
      surfaces.map { |surface| composite(color, alpha, surface) }
    end

    HIGHLIGHTS.each do |n|
      text = srgb(token("--semantic-highlight-#{n}")).first(3)
      worst = (surfaces + backgrounds).map { |background| contrast(text, background) }.min

      assert_operator worst, :>=, MIN_CONTRAST, "--semantic-highlight-#{n} 최저 대비 #{worst.round(2)}"
    end
  end

  test "어두운 테마의 배경색 하이라이트 위 기본 본문 글자는 4.5:1 이상이다" do
    text = srgb(token("--color-text-primary")).first(3)

    HIGHLIGHTS.product(SURFACES) do |n, surface_name|
      *color, alpha = srgb(token("--semantic-highlight-bg-#{n}"))
      background = composite(color, alpha, srgb(token(surface_name)))

      assert_operator contrast(text, background), :>=, MIN_CONTRAST, "--semantic-highlight-bg-#{n} on #{surface_name}"
    end
  end

  private

  def highlight_names(css)
    css.scan(/(#{HIGHLIGHT_NAME.source})\s*:/).flatten
  end

  # 기본 :root와 어두운 테마 블록만 읽고 var() 참조를 따라간다.
  # 밝은 테마에 같은 이름을 추가해도 정의 순서에 영향을 받지 않는다.
  def token(name)
    oklch_token(theme_tokens(:dark, TOKENS), name)
  end
end
