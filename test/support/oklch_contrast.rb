# frozen_string_literal: true
# rbs_inline: enabled

require "strscan"

# tokens.css의 OKLCH 토큰을 읽어 WCAG 대비를 계산하는 테스트 공용 헬퍼.
# ActiveSupport::TestCase에 include해서 쓴다(토큰·색역 검사에 assert와 assert_operator가 필요하다).
module OklchContrast
  TOKENS_PATH = Rails.root.join("app/assets/tailwind/tokens.css")
  GAMUT_EPSILON = 0.001 # 소수 셋째 자리 OKLCH 반올림 오차만 허용한다.
  THEMES = %i[dark light].freeze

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

  # 서비스 override CSS에서 해당 테마에 적용되는 계약 토큰만 읽는다.
  # CSS 선택자 명시도와 선언 순서를 함께 반영하며, @layer·@media·중첩 블록·미지원 선택자는 거부한다.
  def brand_overrides(css, theme)
    raise KeyError, "알 수 없는 테마: #{theme.inspect}" unless THEMES.include?(theme)

    winners = {}
    parse_override_rules(css).each_with_index do |(selectors, body), rule_index|
      declarations = extract_overridable_declarations(body)
      next if declarations.empty?

      specificity = max_matching_specificity(selectors, theme)
      next unless specificity

      declarations.each_with_index do |(name, value), decl_index|
        rank = [ specificity, rule_index, decl_index ]
        winners[name] = [ rank, value ] if winners[name].nil? || (rank <=> winners[name].first) >= 0
      end
    end

    winners.transform_values(&:last)
  end

  # var() 참조를 따라가 OKLCH 값을 [L, C, H] 또는 [L, C, H, alpha]로 돌려준다.
  def oklch_token(values, name, seen = [])
    raise ArgumentError, "순환 var() 참조: #{(seen + [ name ]).join(' -> ')}" if seen.include?(name)

    value = values.fetch(name)
    reference = value.match(/\Avar\((--[\w-]+)\)\z/)
    return oklch_token(values, reference[1], seen + [ name ]) if reference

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

  def parse_override_rules(css)
    scanner = StringScanner.new(css.gsub(%r{/\*.*?\*/}m, ""))
    rules = []

    until scanner.eos?
      prelude = scan_until_chars(scanner, ";{}")
      delimiter = scanner.getch

      case delimiter
      when nil
        break
      when ";"
        next
      when "}"
        raise ArgumentError, "중괄호 짝이 맞지 않는 CSS"
      when "{"
        prelude = prelude.strip
        body = scan_rule_body(scanner, prelude)
        next if prelude.match?(/\A@font-face\b/i)
        raise ArgumentError, "지원하지 않는 at-rule 블록: #{prelude}" if prelude.start_with?("@")

        rules << [ prelude, body ]
      end
    end

    rules
  end

  def scan_rule_body(scanner, prelude)
    body = scan_until_chars(scanner, "{}")
    delimiter = scanner.getch
    raise ArgumentError, "중첩 CSS 블록은 지원하지 않는다: #{prelude}" if delimiter == "{"
    raise ArgumentError, "닫히지 않은 CSS 블록: #{prelude}" unless delimiter == "}"

    body
  end

  def scan_until_chars(scanner, stop_chars)
    stop_pattern = /[#{Regexp.escape(stop_chars)}]/
    plain_pattern = /[^"'#{Regexp.escape(stop_chars)}]+/
    chunk = +""

    until scanner.eos?
      if scanner.match?(/["']/)
        quote = scanner.getch
        chunk << quote << (scanner.scan(/(?:\\.|[^\\#{quote}])*/) || "") << (scanner.getch || "")
      elsif scanner.match?(stop_pattern)
        break
      else
        chunk << (scanner.scan(plain_pattern) || scanner.getch)
      end
    end

    chunk
  end

  def extract_overridable_declarations(body)
    body.scan(/(--[\w-]+):\s*([^;]+)/)
      .filter_map { |name, value| [ name, value.strip ] if name.match?(OVERRIDABLE) }
  end

  def max_matching_specificity(selectors, theme)
    evaluated = split_selector_list(selectors).map { |selector| evaluate_selector(selector, theme) }
    evaluated.filter_map { |matched, specificity| specificity if matched }.max
  end

  def split_selector_list(selectors)
    parts = []
    current = +""
    depth = 0

    selectors.each_char do |char|
      if char == "," && depth.zero?
        parts << current.strip
        current = +""
      else
        depth += 1 if char == "("
        depth -= 1 if char == ")"
        raise ArgumentError, "괄호 짝이 맞지 않는 선택자: #{selectors}" if depth.negative?

        current << char
      end
    end

    raise ArgumentError, "괄호 짝이 맞지 않는 선택자: #{selectors}" unless depth.zero?

    parts << current.strip
  end

  def evaluate_selector(selector, theme)
    raise ArgumentError, "빈 브랜드 override 선택자" if selector.empty?

    scanner = StringScanner.new(selector)
    matched = true
    specificity = [ 0, 0, 0 ]
    at_start = true

    until scanner.eos?
      part_matched, part_spec = consume_selector_part(scanner, theme, at_start, selector)
      matched &&= part_matched
      specificity = specificity.zip(part_spec).map { |a, b| a + b }
      at_start = false
    end

    [ matched, specificity ]
  end

  def consume_selector_part(scanner, theme, at_start, full_selector)
    if at_start && scanner.scan(/html(?![\w-])/)
      [ true, [ 0, 0, 1 ] ]
    elsif scanner.scan(/:root(?![\w-])/)
      [ true, [ 0, 1, 0 ] ]
    elsif scanner.scan(/\.(?:theme-)?light(?![\w-])/)
      [ theme == :light, [ 0, 1, 0 ] ]
    elsif scanner.scan(/\.(?:theme-)?dark(?![\w-])/)
      [ theme == :dark, [ 0, 1, 0 ] ]
    elsif (pseudo = scanner.scan(/:(?:not|is|where)\(/))
      evaluate_pseudo_selector(pseudo, scan_balanced_parens(scanner, full_selector), theme)
    else
      raise ArgumentError, "지원하지 않는 브랜드 override 선택자: #{full_selector}"
    end
  end

  def evaluate_pseudo_selector(pseudo, inner, theme)
    results = split_selector_list(inner).map { |item| evaluate_selector(item, theme) }
    max_spec = results.map(&:last).max

    case pseudo
    when ":not("
      [ results.none?(&:first), max_spec ]
    when ":is("
      [ results.any?(&:first), max_spec ]
    when ":where("
      [ results.any?(&:first), [ 0, 0, 0 ] ]
    end
  end

  def scan_balanced_parens(scanner, full_selector)
    content = +""
    depth = 1

    until scanner.eos?
      char = scanner.getch
      depth += 1 if char == "("
      depth -= 1 if char == ")"
      return content if depth.zero?

      content << char
    end

    raise ArgumentError, "괄호 짝이 맞지 않는 선택자: #{full_selector}"
  end

  def encode(channel)
    channel <= 0.0031308 ? 12.92 * channel : (1.055 * (channel**(1 / 2.4))) - 0.055
  end

  def luminance(rgb)
    red, green, blue = rgb.first(3).map { |c| c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055)**2.4 }
    (0.2126 * red) + (0.7152 * green) + (0.0722 * blue)
  end
end
