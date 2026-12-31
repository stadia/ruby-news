# frozen_string_literal: true
# rbs_inline: enabled

# tokens.css의 OKLCH 토큰을 읽어 WCAG 대비를 계산하는 테스트 공용 헬퍼.
# ActiveSupport::TestCase에 include해서 쓴다(토큰·색역 검사에 assert와 assert_operator가 필요하다).
module OklchContrast
  TOKENS_PATH = Rails.root.join("app/assets/tailwind/tokens.css")
  GAMUT_EPSILON = 0.001 # 소수 셋째 자리 OKLCH 반올림 오차만 허용한다.

  BLOCKS = {
    base: /^    :root \{(.*?)^    \}/m,
    dark: /^    :root,\s*\.theme-dark,\s*\.dark \{(.*?)^    \}/m,
    light: /^    \.theme-light,\s*\.light \{(.*?)^    \}/m
  }.freeze

  # CSS 캐스케이드 순서로 블록을 합쳐 이름 → 값 Hash를 만든다(뒤 블록이 이긴다).
  # dark 셀렉터가 :root를 겸하므로 light는 base → dark → light, dark는 base → dark다.
  def theme_tokens(theme, css = TOKENS_PATH.read)
    order = theme == :light ? [ :base, :dark, :light ] : [ :base, theme ]
    order.map { |block| css[BLOCKS.fetch(block), 1] or raise "tokens.css에서 #{block} 블록을 찾지 못했다" }
      .join("\n").scan(/(--[\w-]+):\s*([^;]+);/).to_h
  end

  # 서비스가 바꿀 수 있는 색 토큰(DESIGN.md §11 계약: 그 밖의 색은 고정).
  OVERRIDABLE = /\A--(?:brand-primary(?:-(?:hover|light|dark|deep))?|semantic-(?:brand(?:-solid(?:-hover)?)?|(?:link|accent-text)(?:-hover)?))\z/
  LIGHT_ONLY = /\A(?::root|html)?\.(?:theme-)?light\z/
  DARK_ONLY = /:not\(|\.(?:theme-)?dark\z/

  # 서비스 override CSS에서 해당 테마에 적용되는 계약 토큰만 읽는다. 뒤 선언이 이긴다.
  def brand_overrides(css, theme)
    other_theme = theme == :light ? DARK_ONLY : LIGHT_ONLY
    css.gsub(%r{/\*.*?\*/}m, "").scan(/([^{}]+)\{([^{}]*)\}/)
      .reject { |selectors, _| selectors.split(/,(?![^(]*\))/).all? { |selector| selector.strip.match?(other_theme) } }
      .flat_map { |_, body| body.scan(/(--[\w-]+):\s*([^;]+)/) }
      .filter_map { |name, value| [ name, value.strip ] if name.match?(OVERRIDABLE) }.to_h
  end

  # var() 참조를 따라가 OKLCH 값을 [L, C, H] 또는 [L, C, H, alpha]로 돌려준다.
  def oklch_token(values, name)
    value = values.fetch(name)
    reference = value.match(/\Avar\((--[\w-]+)\)\z/)
    return oklch_token(values, reference[1]) if reference

    match = value.match(/\Aoklch\(([\d.]+) ([\d.]+) ([\d.]+)(?: \/ ([\d.]+))?\)\z/)

    assert match, "#{name} OKLCH 토큰이 없다"
    match.captures.compact.map(&:to_f)
  end

  # OKLCH → sRGB(0..1). 마지막 원소는 알파(없으면 1).
  def srgb((lightness, chroma, hue, alpha))
    a = chroma * Math.cos(hue * Math::PI / 180)
    b = chroma * Math.sin(hue * Math::PI / 180)
    l = (lightness + (0.3963377774 * a) + (0.2158037573 * b))**3
    m = (lightness - (0.1055613458 * a) - (0.0638541728 * b))**3
    s = (lightness - (0.0894841775 * a) - (1.2914855480 * b))**3
    linear = [
      (4.0767416621 * l) - (3.3077115913 * m) + (0.2309699292 * s),
      (-1.2684380046 * l) + (2.6097574011 * m) - (0.3413193965 * s),
      (-0.0041960863 * l) - (0.7034186147 * m) + (1.7076147010 * s)
    ]
    linear.each do |channel|
      assert_operator channel, :>=, -GAMUT_EPSILON, "sRGB 색역 하한 초과: #{linear.inspect}"
      assert_operator channel, :<=, 1 + GAMUT_EPSILON, "sRGB 색역 상한 초과: #{linear.inspect}"
    end
    linear.map { |channel| encode(channel.clamp(0.0, 1.0)) } + [ alpha || 1.0 ]
  end

  def composite(color, alpha, surface)
    color.zip(surface.first(3)).map { |top, bottom| (top * alpha) + (bottom * (1 - alpha)) }
  end

  def contrast(one, other)
    unless [ one, other ].all? { |color| color.fetch(3, 1.0) == 1.0 }
      raise ArgumentError, "반투명 색은 배경에 합성한 뒤 대비를 계산해야 한다"
    end

    high, low = [ luminance(one), luminance(other) ].sort.reverse
    (high + 0.05) / (low + 0.05)
  end

  private

  def encode(channel)
    channel <= 0.0031308 ? 12.92 * channel : (1.055 * (channel**(1 / 2.4))) - 0.055
  end

  def luminance(rgb)
    red, green, blue = rgb.first(3).map { |c| c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055)**2.4 }
    (0.2126 * red) + (0.7152 * green) + (0.0722 * blue)
  end
end
