# 디자인 시스템 개정 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use rubypowers:subagent-driven-development (recommended) or rubypowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** DESIGN.md를 방향 A(다듬은 다크, 라이트·다크 공통) 규칙과 서비스별 테마 계약으로 개정한다. 그 계약(브랜드 대비, 글꼴 토큰)을 테스트로 고정한다.

**Architecture:**
- 토큰 원본은 그대로 `app/assets/tailwind/tokens.css`다. 이번 변경은 동작을 바꾸지 않는다.
  - 글꼴을 `--app-font-sans` 토큰으로 승격한다(서비스 override 지점).
  - 브랜드 대비 계약을 minitest로 검증한다.
- 기존 `test/assets/highlight_palette_test.rb`의 OKLCH→sRGB 대비 계산을 공용 헬퍼로 꺼내 재사용한다.
- 화면 규칙(기사 카드 위계, AI 요약 박스, 원문 보기, 단일 칼럼)은 DESIGN.md에 문서로 추가한다. 이 규칙의 구현은 SPA 1단계에서 한다. Phlex 기사 화면은 다시 만들지 않는다(스펙 결정).

**Tech Stack:** Tailwind v4 CSS 토큰, Minitest, Markdown

**Spec:** `docs/rubypowers/specs/2026-12-01-design-system-revision-design.md`

**사전 계산값:** 현재 토큰 기준 브랜드 쌍의 WCAG 대비.
- 다크: brand-foreground/brand-solid 5.02, accent-text/bg-app 10.23, accent-text/surface-elevated 8.37, border-brand/bg-app 7.84, border-brand/surface-elevated 6.42
- 라이트: 5.02, 4.80, 5.02, 4.80, 5.02

모두 기준을 통과하므로 브랜드 색 값은 바꾸지 않는다.

---

## File Structure

| 파일 | 변경 | 책임 |
|---|---|---|
| `test/support/oklch_contrast.rb` | Create | tokens.css 블록 파싱, var() 해석, OKLCH→sRGB, WCAG 대비 계산 (테스트 공용) |
| `test/test_helper.rb` | Modify | 위 헬퍼 require |
| `test/assets/highlight_palette_test.rb` | Modify | private 수학 함수를 헬퍼로 교체 (동작 동일) |
| `test/assets/brand_contrast_test.rb` | Create | 서비스 테마 계약: 브랜드 쌍 대비를 라이트·다크에서 검증 |
| `app/assets/tailwind/tokens.css` | Modify | `--app-font-sans` 추가 |
| `app/assets/tailwind/site.css` | Modify | `body` 글꼴을 `var(--app-font-sans)`로 |
| `test/assets/font_token_test.rb` | Create | 글꼴 토큰 정의와 사용 검증 |
| `DESIGN.md` | Modify | §1·§3·§4·§5·§9·§11·§12 개정 |

---

### Task 1: 대비 계산 헬퍼 추출 (리팩터링, 동작 동일)

**Files:**
- Create: `test/support/oklch_contrast.rb`
- Modify: `test/test_helper.rb:19`
- Modify: `test/assets/highlight_palette_test.rb`

- [ ] **Step 1: 기존 테스트가 통과하는지 기준선 확인**

Run: `bin/rails test test/assets/highlight_palette_test.rb`
Expected: `5 runs, ... 0 failures, 0 errors`

- [ ] **Step 2: 헬퍼 모듈 작성**

`test/support/oklch_contrast.rb`:

```ruby
# frozen_string_literal: true

# tokens.css의 OKLCH 토큰을 읽어 WCAG 대비를 계산하는 테스트 공용 헬퍼.
# ActiveSupport::TestCase에 include해서 쓴다(색역 검사에 assert_operator가 필요하다).
module OklchContrast
  TOKENS_PATH = Rails.root.join("app/assets/tailwind/tokens.css")
  GAMUT_EPSILON = 0.001 # 소수 셋째 자리 OKLCH 반올림 오차만 허용한다.

  BLOCKS = {
    base: /^    :root \{(.*?)^    \}/m,
    dark: /^    :root,\s*\.theme-dark,\s*\.dark \{(.*?)^    \}/m,
    light: /^    \.theme-light,\s*\.light \{(.*?)^    \}/m
  }.freeze

  # 기본 :root 다음에 테마 블록을 읽어 이름 → 값 Hash를 만든다(뒤 블록이 이긴다).
  def theme_tokens(theme, css = TOKENS_PATH.read)
    [ :base, theme ].map { |block| css[BLOCKS.fetch(block), 1].to_s }
      .join("\n").scan(/(--[\w-]+):\s*([^;]+);/).to_h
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
```

- [ ] **Step 3: test_helper에서 require**

`test/test_helper.rb`의 `require_relative "support/test_database_guard"` 바로 아래에 추가한다.

```ruby
require_relative "support/oklch_contrast"
```

- [ ] **Step 4: highlight_palette_test.rb를 헬퍼로 교체**

1. 클래스 첫 줄에 `include OklchContrast`를 추가한다.
2. 상수 `GAMUT_EPSILON`을 삭제한다(헬퍼에 있다).
3. `token`과 private 수학 메서드를 교체한다. 수학 메서드는 `srgb`, `encode`, `composite`, `contrast`, `luminance`다.
   - `private` 아래의 `def token(name)` … `def luminance(rgb)` … `end`까지(파일 끝 `end` 직전)를 지운다.
   - 그 자리에 아래 코드를 넣는다. `highlight_names`는 그대로 둔다.

```ruby
  # 기본 :root와 어두운 테마 블록만 읽고 var() 참조를 따라간다.
  # 밝은 테마에 같은 이름을 추가해도 정의 순서에 영향을 받지 않는다.
  def token(name)
    oklch_token(theme_tokens(:dark, TOKENS), name)
  end
```

`BASE_TOKENS`와 `DARK_TOKENS` 상수가 이제 쓰이지 않으면 삭제한다. 확인은 `grep -n "BASE_TOKENS\|DARK_TOKENS" test/assets/highlight_palette_test.rb`로 하고, 정의 줄만 남았으면 지운다.

- [ ] **Step 5: 같은 결과로 통과하는지 확인**

Run: `bin/rails test test/assets/highlight_palette_test.rb`
Expected: Step 1과 같은 `5 runs, 0 failures, 0 errors`

- [ ] **Step 6: RuboCop**

Run: `bin/rubocop test/support/oklch_contrast.rb test/assets/highlight_palette_test.rb test/test_helper.rb`
Expected: `no offenses detected`

- [ ] **Step 7: Commit**

```bash
git add test/support/oklch_contrast.rb test/test_helper.rb test/assets/highlight_palette_test.rb
git commit -m "test(assets): OKLCH 대비 계산을 공용 헬퍼로 추출

highlight_palette_test의 private 수학 함수를 test/support/oklch_contrast.rb로
옮긴다. 라이트 테마 블록 파싱을 추가해 브랜드 대비 테스트에서 재사용한다.
동작 변화 없음 — highlight_palette_test 5건 동일하게 통과.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: 서비스 테마 계약 — 브랜드 대비 테스트

**Files:**
- Create: `test/assets/brand_contrast_test.rb`

- [ ] **Step 1: 테스트 작성**

이 테스트는 현재 토큰으로도 통과한다(사전 계산값 참조). 목적은 RED→GREEN이 아니라 **계약 고정**이다. 대신 Step 2에서 일부러 깨 보아 테스트가 실제로 잡아내는지 확인한다.

`test/assets/brand_contrast_test.rb`:

```ruby
# frozen_string_literal: true

require "test_helper"

# DESIGN.md §11 서비스별 테마 계약: 서비스가 브랜드 색 5단계를 override해도
# 아래 쌍은 라이트·다크 두 테마 모두에서 기준을 넘어야 한다.
# override 파일을 검증할 때도 같은 쌍과 기준을 쓴다.
class BrandContrastTest < ActiveSupport::TestCase
  include OklchContrast

  WHITE = [ 1.0, 0.0, 0.0 ].freeze # --brand-foreground (흰 글자)
  TEXT = 4.5
  NON_TEXT = 3.0

  # [설명, 전경 토큰, 배경 토큰, 기준]
  PAIRS = [
    [ "흰 글자 on bg-brand-solid (원문 보기 버튼)", :white, "--semantic-brand-solid", TEXT ],
    [ "text-accent-text on bg-app", "--semantic-accent-text", "--color-bg-primary", TEXT ],
    [ "text-accent-text on bg-surface-elevated (AI 요약 라벨)", "--semantic-accent-text", "--color-bg-elevated", TEXT ],
    [ "text-link on bg-app", "--semantic-link", "--color-bg-primary", TEXT ],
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
```

- [ ] **Step 2: 일부러 깨서 테스트가 잡는지 확인**

`app/assets/tailwind/tokens.css`의 `--brand-primary-dark: oklch(0.527 0.137 150);`를 임시로 `oklch(0.700 0.137 150);`로 바꾼다.

Run: `bin/rails test test/assets/brand_contrast_test.rb`
Expected: FAIL. 적어도 `dark: 흰 글자 on bg-brand-solid`, `light: text-accent-text on bg-app` 등이 실패해야 한다.

바꾼 값을 원래대로 되돌린다: `git checkout app/assets/tailwind/tokens.css`

- [ ] **Step 3: 통과 확인**

Run: `bin/rails test test/assets/brand_contrast_test.rb`
Expected: `12 runs, 12 assertions, 0 failures, 0 errors`

- [ ] **Step 4: RuboCop 후 Commit**

Run: `bin/rubocop test/assets/brand_contrast_test.rb` → `no offenses detected`

```bash
git add test/assets/brand_contrast_test.rb
git commit -m "test(assets): 서비스 테마 계약 브랜드 대비 테스트 추가

브랜드 색 override가 지켜야 할 6개 쌍을 라이트·다크에서 검증한다.
현재 최저값은 라이트 accent-text/bg-app 4.80:1. 브랜드 토큰을 임시로
밝게 바꾸면 실패함을 확인했다.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: 글꼴 토큰 `--app-font-sans`

**Files:**
- Create: `test/assets/font_token_test.rb`
- Modify: `app/assets/tailwind/tokens.css` (`:root` 블록, Spacing Scale 위)
- Modify: `app/assets/tailwind/site.css:3`

- [ ] **Step 1: 실패하는 테스트 작성**

`test/assets/font_token_test.rb`:

```ruby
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
```

- [ ] **Step 2: 실패 확인**

Run: `bin/rails test test/assets/font_token_test.rb`
Expected: 2 failures. 첫 번째는 `KeyError: key not found: "--app-font-sans"`, 두 번째는 `Expected ... to match`다.

- [ ] **Step 3: 토큰 추가**

`app/assets/tailwind/tokens.css`의 `:root {` 블록 안, `/* ==== Spacing Scale` 주석 바로 위에 추가한다.

```css
        /* ========================================
       Typography
       서비스별 테마가 override하는 글꼴 지점(DESIGN.md §11).
       Tailwind --font-* 네임스페이스와 겹치지 않게 앱 전용 이름을 쓴다.
       ======================================== */
        --app-font-sans: "Noto Sans KR", sans-serif;

```

- [ ] **Step 4: site.css가 토큰을 쓰게 변경**

`app/assets/tailwind/site.css` 3행:

```css
    font-family: var(--app-font-sans);
```

- [ ] **Step 5: 통과 확인**

Run: `bin/rails test test/assets/font_token_test.rb test/assets/brand_contrast_test.rb test/assets/highlight_palette_test.rb`
Expected: `19 runs, 0 failures, 0 errors`

- [ ] **Step 6: CSS 빌드 확인**

Run: `bin/rails tailwindcss:build 2>&1 | tail -3 && grep -c "app-font-sans" app/assets/builds/tailwind.css`
Expected: 빌드 오류가 없고 count ≥ 2(정의 1 + 사용 1)

- [ ] **Step 7: Commit**

```bash
git add app/assets/tailwind/tokens.css app/assets/tailwind/site.css test/assets/font_token_test.rb
git commit -m "feat(design): 본문 글꼴을 --app-font-sans 토큰으로 승격

서비스별 테마가 글꼴을 override할 지점을 만든다. 값은 기존과 같은
Noto Sans KR이라 화면 변화는 없다.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: DESIGN.md 개정

**Files:**
- Modify: `DESIGN.md`

각 Step은 정확한 기존 문자열을 새 문자열로 바꾼다(Edit 도구 사용).

- [ ] **Step 1: 머리말 base theme (12행)**

Old: `> Base theme: Spotify-inspired dark interface`
New: `> Base theme: Refined dark-first news interface (light theme equally supported)`

- [ ] **Step 2: §1 첫 두 문단 (39행~)**

Old:
```
Al News is a Spotify-inspired content platform for AI/tech news. The interface lives in a near-black depth range, borrowing Spotify's strongest visual traits: immersive darkness, compact scan-friendly density, restrained accent usage, rounded tactile controls, and content-first hierarchy.

Unlike a music player, the primary content is article metadata, summaries, tags, author identity, and discussion threads. The atmosphere is professional and tech-focused, dense but readable in Korean, modern and dark by default with light theme compatibility maintained through semantic tokens.
```
New:
```
Al News is a content platform for AI/tech news with a refined dark-first interface. Its visual traits are a deep near-black canvas, compact scan-friendly density, restrained accent usage, rounded tactile controls, and content-first hierarchy. The light theme is a first-class equal: every rule below applies to both themes through semantic tokens.

The primary content is article metadata, AI summaries, tags, author identity, and discussion threads. The atmosphere is professional and tech-focused, dense but readable in Korean. The same system is the default theme of the standalone SPA frontend, which other news services re-brand through the theme contract in §11.
```

- [ ] **Step 3: §3 Typography Principles의 Spotify 언급 (162행)**

Old: `- Slightly more breathing room than Spotify for Korean readability`
New: `- Generous line height and spacing for Korean readability`

그리고 §3 Font Family의 `- **Primary**: \`Noto Sans KR\`, fallback: \`sans-serif\``을 다음으로 바꾼다.

```
- **Primary**: `var(--app-font-sans)` = `Noto Sans KR`, fallback: `sans-serif` (서비스 테마가 override하는 지점, §11)
```

- [ ] **Step 4: §4에 기사 화면 규칙 추가**

`### Inputs (RubyUI::Input)` 바로 위에 삽입한다.

````
### Article Card (목록)

위계는 고정한다. 출처 · 시간 → 제목 → 요약 → 태그 · 반응 수.

| 요소 | 스타일 |
|------|--------|
| 출처 · 시간 | `text-xs text-content-muted` |
| 제목 | `text-base md:text-lg font-bold text-content`, 카드 전체 링크 |
| 요약 | `text-sm leading-relaxed text-content-secondary`, 2~3줄 |
| 태그 · 반응 수 | `text-xs text-content-muted`, 반응 수는 오른쪽 정렬 |
| 카드 | `bg-surface-elevated rounded-xl p-4 md:p-5` (라이트는 `border border-border-strong`) |
| 카드 간격 | 목록 `gap-3 md:gap-4` |

### AI Summary Box (상세)

```text
bg-surface-elevated border-l-4 border-brand rounded-lg p-4
  라벨: text-xs font-bold text-accent-text  "AI 요약"
  본문: text-sm leading-relaxed text-content-secondary (불릿 목록)
```
- 대비: 라벨 다크 8.37 / 라이트 5.02, 테두리(비텍스트) 다크 6.42 / 라이트 5.02 (§9).

### Article Actions (상세)

- **원문 보기**는 상세 화면의 유일한 Primary 버튼(`bg-brand-solid text-brand-foreground rounded-full`)이다.
- 좋아요 · 부스트는 Secondary(`bg-surface-muted text-content-secondary rounded-full`)이다.
````

- [ ] **Step 5: §5 Layout에 읽기 폭 추가**

`### Whitespace Philosophy` 바로 위에 삽입한다.

```
### Article Detail Layout

- 단일 칼럼, 읽기 폭 `max-w-2xl mx-auto` (모바일·데스크톱 같은 구조)
- 순서: 출처·시간 → 제목 → 행동 버튼 → AI 요약 → 유사 기사(2열 그리드, 모바일 1열) → 댓글
- 사이드바를 두지 않는다
```

그리고 §5 Whitespace Philosophy 문단(268행)을 바꾼다.

Old: `Dense, scan-friendly layout that balances Korean readability with Spotify's compact information density. Space is functional, not decorative — tight metadata blocks, standard card padding, loosened reading areas.`
New: `Dense, scan-friendly layout balanced with Korean readability. Space is functional, not decorative — tight metadata blocks, standard card padding, loosened reading areas (AI summary, comments).`

- [ ] **Step 6: §9 Contrast Validation Pairs에 브랜드 쌍 추가**

목록 끝(`- Lexxy 글자색 ...` 줄 다음)에 추가한다.

```
- 브랜드 쌍(서비스 테마 계약, `test/assets/brand_contrast_test.rb`) — 다크 / 라이트
  - 흰 글자 on `bg-brand-solid`: 5.02 / 5.02 (≥4.5)
  - `text-accent-text` on `bg-app`: 10.23 / 4.80 (≥4.5)
  - `text-accent-text` on `bg-surface-elevated`: 8.37 / 5.02 (≥4.5)
  - `text-link` on `bg-app`: 10.23 / 4.80 (≥4.5)
  - `ring-brand` on `bg-app`: 7.84 / 4.80 (≥3)
  - `border-brand` on `bg-surface-elevated`: 6.42 / 5.02 (≥3)
```

- [ ] **Step 7: §11에 서비스별 테마 계약 추가**

`## 12. Decisions Log` 바로 위(§11의 `---` 앞)에 삽입한다.

```
### Service Theme Contract

SPA 프런트엔드를 다른 뉴스 서비스가 쓸 때, 서비스가 바꿀 수 있는 범위다.

| 구분 | 토큰 | 규칙 |
|------|------|------|
| override 허용 | `--brand-primary`, `--brand-primary-hover`, `--brand-primary-light`, `--brand-primary-dark`, `--brand-primary-deep` | 라이트·다크 매핑 모두에서 §9 브랜드 쌍 기준 통과 |
| override 허용 | `--app-font-sans` | 한국어 글리프 지원 글꼴 |
| override 허용 | 로고(SPA 설정 `logo_url`) | — |
| 고정 | `--neutral-*`, status·semantic 상태 토큰, spacing, radius, shadow, 타이포 크기 | 서비스가 바꾸지 않는다 |

- override는 별도 CSS 파일(SPA의 `config/spa/tokens.css`)로 `:root`에 브랜드 primitive만 다시 선언한다. semantic 매핑(`--semantic-*`)은 primitive를 참조하므로 따라 바뀐다.
- 검증 기준과 쌍 목록은 `test/assets/brand_contrast_test.rb`가 원본이다.
```

- [ ] **Step 8: §12 Decisions Log에 항목 추가**

마지막 항목 다음에 추가한다.

```
- `2026-12-01` — 디자인 시스템 개정(`docs/rubypowers/specs/2026-12-01-design-system-revision-design.md`). 방향 A "다듬은 다크"(라이트 동등 지원) 채택, Spotify 참조 서술 제거. 기사 카드 위계·AI 요약 박스·원문 보기 Primary·상세 단일 칼럼(`max-w-2xl`) 규칙 추가 — 구현은 SPA, Phlex 기사 화면은 재작업하지 않는다. 서비스 테마 계약: 브랜드 primitive 5단계·`--app-font-sans`·로고만 override, 브랜드 대비는 `test/assets/brand_contrast_test.rb`로 고정.
```

- [ ] **Step 9: 남은 Spotify 언급 확인**

Run: `grep -n "Spotify" DESIGN.md`
Expected: 출력 없음

- [ ] **Step 10: Commit**

```bash
git add DESIGN.md
git commit -m "docs(design): 방향 A 화면 규칙과 서비스 테마 계약으로 DESIGN.md 개정

Spotify 참조를 브랜드 중립 서술로 바꾸고, 기사 카드 위계·AI 요약 박스·
원문 보기·상세 단일 칼럼 규칙과 서비스 테마 계약(§11), 브랜드 대비
수치(§9), 결정 로그(§12)를 추가한다.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: 전체 검증

**Files:** 없음 (검증만)

- [ ] **Step 1: 시각 회귀 확인 (라이트·다크)**

`bin/dev`로 앱을 띄운다. 아래 화면을 다크와 라이트에서 각각 연다(테마 토글).
- `/`(홈)
- `/articles`
- 임의 기사 상세
- 임의 프로필
- `/blog_posts/new`(로그인 필요)
- `/login`

본문 글꼴이 Noto Sans KR 그대로인지 확인한다. DevTools Computed → `font-family`가 `"Noto Sans KR", sans-serif`여야 한다. 레이아웃 변화도 없어야 한다. 이번 변경은 글꼴 토큰 경유 외에 시각 변화가 없어야 정상이다.

- [ ] **Step 2: 전체 테스트**

Run: `bundle exec rspec && bin/rails test`
Expected: 두 스위트 모두 `0 failures, 0 errors`

- [ ] **Step 3: 품질 게이트**

Run: `bin/rake quality`
Expected: 모든 게이트 PASS. 결과 수치(라인/브랜치 커버리지, Flog 최대값)를 PR 설명에 기록한다.

- [ ] **Step 4: graphify 갱신**

Run: `graphify update .`
