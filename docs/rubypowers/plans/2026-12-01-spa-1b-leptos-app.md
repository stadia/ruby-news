# SPA 1단계-B: Leptos 앱(`web/`) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use rubypowers:subagent-driven-development (recommended) or rubypowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 기사 목록(`/articles`)·그 밖의 뉴스(`/others`)·태그(`/tag/:keyword`)·상세(`/articles/:slug`)를 그리는 Leptos CSR 앱을 `web/`에 만들고 CI에서 검증한다. Rails 라우트는 바꾸지 않으므로 운영 화면에는 영향이 없다.

**Architecture:**
- `web/`은 독립 Rust 크레이트다. `web/` 밖의 파일을 런타임에도 빌드 시에도 참조하지 않는다. 토큰 CSS는 이번에 한 번 복사한 사본을 갖는다.
- 백엔드와는 1단계-A에서 만든 HTTP 계약(`swagger/v1/swagger.yaml`, meta 계약, 같은 출처 쿠키 인증)으로만 연결된다.
- 데이터 로딩은 `LocalResource`, 변경(좋아요·부스트, 더 보기)은 `Action::new_local`을 쓴다.
- 순수 로직(경로 계산, 오류 매핑, i18n, 날짜 포맷, depth 들여쓰기)은 네이티브 `cargo test`로, 핵심 컴포넌트 3개는 `wasm-bindgen-test`(headless Chrome)로 검증한다.
- 계약 fixture(`web/contract/*.json`)는 손으로 쓰지 않고 실제 API 응답을 캡처한다.

**Tech Stack:** Rust 1.100.1(edition 2024), Leptos 0.9.0-rc1(csr) + leptos_router 0.9.0-rc1, gloo-net 0.8, serde, Trunk 0.22.2, Tailwind CSS 4.3.4(Trunk 내장 standalone CLI + typography 플러그인), wasm-pack 0.15, wasm-bindgen-test

**Spec:** `docs/rubypowers/specs/2026-12-01-rails-api-spa-split-design.md` (Leptos 앱 `web/`, 테스트 > Leptos·계약 검사, CI·배포 > CI)

**선행:** 1단계-A(#1206, main 머지됨). 상세·유사·댓글·meta API와 `cookie_auth` 계약이 있다.

**이 계획에서 하지 않는 것(1단계-C):**
- `SpaController` 셸 서빙, `<!--HEAD-->` 렌더링, `config/routes.rb`의 SPA 경로 블록(라우트 전환)
- `config/spa/config.json`·`config/spa/tokens.css`와 Docker rust builder stage. 서비스 토큰 override 파일의 대비 검증도 override 파일과 함께 C에서 한다.
- 로그인 `return_to` 복원, `GET /articles/:slug/posts/new`와 `comment_url`
- 목록 검색창·Google 검색 탭. SPA는 `?search=` 쿼리만 API로 넘긴다. 검색 UI를 SPA에 넣을지는 라우트 전환(C) 전에 정한다.

**스펙과 다르게 정한 점:**
1. 스펙은 Leptos 0.8 안정판을 적었다. 사용자 지시("0.9.0-rc1 써라. 곧 정식 나오겠지")로 **0.9.0-rc1**을 쓴다. 0.9 정식이 나오면 `Cargo.toml`의 두 버전을 올린다.
2. 스펙의 파일 목록에 더해 `components/icon.rs`(Hero 아이콘 SVG), `components/site_header.rs`(내비게이션·테마 전환), `pages/article_list.rs`(목록 세 화면 공용 본체), `pages/not_found.rs`를 둔다.
3. 개발 서버는 `trunk serve --public-url /`로 루트에서 띄운다. `public_url = "/spa-assets/"`인 채로 띄우면 Trunk가 `/spa-assets/` 아래만 서빙해 `/articles` 같은 SPA 경로가 404가 된다. 앱이 읽는 `/spa-assets/config.json`은 Trunk 프록시가 같은 서버의 `/config.json`으로 넘긴다. release 빌드는 그대로 `/spa-assets/`를 쓴다.
4. 계약 fixture를 실제 응답으로 만드는 opt-in spec(`spec/requests/spa_contract_fixtures_spec.rb`)을 추가한다. Rails 쪽 테스트 파일이 `web/`에 쓰는 방향이라 "`web/`은 바깥을 참조하지 않는다" 규칙과 충돌하지 않는다.

**환경:**
- Rails 테스트는 PostgreSQL 18 기준이다: `export TEST_DATABASE_URL=postgres://postgres:postgres@localhost:5433/ra-news_test`. DB가 없으면 `docker run -d --rm --name ra-pg18-test -p 5433:5432 -e POSTGRES_PASSWORD=postgres ghcr.io/stadia/ra-pg:18` 후 `RAILS_ENV=test bin/rails db:create:primary db:schema:load:primary`.
- 로컬 Rails 개발 서버(`bin/dev`)는 이 계획에서 띄우지 않는다. 개발 환경 DB 설정을 먼저 확인하기 전에는 실제 데이터에 붙을 수 있다. 화면 확인은 Task 9의 fixture 스텁 API로 한다.
- `web/` 명령은 모두 `cd web` 후 실행한다.

---

## File Structure

| 파일 | 변경 | 책임 |
|---|---|---|
| `web/rust-toolchain.toml` | Create | Rust 1.100.1, wasm32 타깃, clippy·rustfmt 고정 |
| `web/Cargo.toml` | Create | 의존성과 release 프로필 |
| `web/src/lib.rs` | Create | 모듈 선언(테스트가 라이브러리로 접근) |
| `web/src/main.rs` | Create | wasm 진입점 |
| `web/src/types.rs` | Create | API 응답 타입(serde) |
| `web/contract/*.json` | Create | 실제 API 응답 fixture 6종 |
| `web/tests/contract.rs` | Create | fixture → 타입 역직렬화 테스트 |
| `spec/requests/spa_contract_fixtures_spec.rb` | Create | fixture 재생성(opt-in) |
| `web/src/api.rs` | Create | fetch 래퍼, `{error}` → `ApiError`, 401 → 로그인 이동 |
| `web/src/config.rs` | Create | `/spa-assets/config.json` 로드 |
| `web/src/i18n.rs`, `web/locales/{ko,ja}.json` | Create | `<html lang>` 로케일, `t`, 날짜 포맷 |
| `web/src/meta.rs` | Create | 경로 변경 시 meta 계약으로 제목·설명 갱신 |
| `web/src/components/*.rs` | Create | 아이콘, 기사 카드, 댓글, 좋아요·부스트, 더 보기, 헤더 |
| `web/tests/web.rs` | Create | 핵심 컴포넌트 3개 브라우저 테스트 |
| `web/src/pages/*.rs` | Create | 목록 3종(공용 본체), 상세, 404 |
| `web/src/app.rs` | Create | config → i18n → Router |
| `web/index.html`, `web/Trunk.toml`, `web/config.json` | Create | 셸 템플릿(`<!--HEAD-->`), 빌드·개발 서버, 개발용 설정 |
| `web/style/tokens.css`, `web/style/app.css` | Create | 토큰 사본, Tailwind v4 진입점 |
| `web/README.md` | Create | 개발·검증 명령 |
| `.gitignore`, `.dockerignore` | Modify | `web/target`, `web/dist` 제외 |
| `.github/workflows/ci.yml` | Modify | `web` job |
| `AGENTS.md` | Modify | SPA 작성 규칙(스펙 "롤백과 정리" 절) |
| `docs/rubypowers/specs/2026-12-01-rails-api-spa-split-design.md` | Modify | 1단계-A 구현과 어긋난 서술 정정 |

---

### Task 0: 도구와 크레이트 골격

**Files:**
- Create: `web/rust-toolchain.toml`, `web/Cargo.toml`, `web/src/lib.rs`, `web/src/main.rs`
- Modify: `.gitignore`, `.dockerignore`

- [ ] **Step 1: 도구 설치 확인**

Run:
```bash
rustup target add wasm32-unknown-unknown
command -v trunk || brew install trunk
command -v wasm-pack || brew install wasm-pack
trunk --version && wasm-pack --version
```
Expected: `trunk 0.22.x`, `wasm-pack 0.15.x`. Chrome이 설치돼 있어야 한다(`wasm-pack test --chrome`가 chromedriver를 내려받는다).

- [ ] **Step 2: 툴체인과 Cargo.toml**

`web/rust-toolchain.toml`:

```toml
[toolchain]
channel = "1.100.1"
targets = ["wasm32-unknown-unknown"]
components = ["clippy", "rustfmt"]
```

`web/Cargo.toml`:

```toml
[package]
name = "news-spa"
version = "0.1.0"
edition = "2024"
publish = false

[dependencies]
leptos = { version = "0.9.0-rc1", features = ["csr"] }
leptos_router = "0.9.0-rc1"
gloo-net = { version = "0.8", default-features = false, features = ["http", "json"] }
serde = { version = "1", features = ["derive"] }
serde_json = "1"
wasm-bindgen = "0.2"
web-sys = { version = "0.3", features = [
  "Document",
  "DomTokenList",
  "Element",
  "HtmlElement",
  "HtmlHeadElement",
  "Location",
  "NodeList",
  "Storage",
  "Window",
] }

[dev-dependencies]
wasm-bindgen-test = "0.3"

[profile.release]
opt-level = "z"
lto = true
codegen-units = 1
```

- [ ] **Step 3: 빈 라이브러리와 진입점**

`web/src/lib.rs`는 빈 파일로 만든다(이후 Task마다 `pub mod` 줄을 더한다).

```rust
```

`web/src/main.rs`(Task 9에서 앱 시작 코드로 바꾼다):

```rust
fn main() {}
```

- [ ] **Step 4: 빌드 산출물 제외**

`.gitignore` 끝에 추가한다.

```gitignore
# SPA(web/) 빌드 산출물
/web/target
/web/dist
```

`.dockerignore` 끝에 같은 두 줄을 추가한다(1단계-C의 rust builder stage는 `web/`만 따로 복사한다).

```gitignore
/web/target
/web/dist
```

- [ ] **Step 5: 빌드 확인**

Run: `cd web && cargo check --target wasm32-unknown-unknown`
Expected: `Finished`. 처음에는 의존성을 내려받느라 몇 분 걸린다. `Cargo.lock`이 생긴다(커밋 대상).

- [ ] **Step 6: Commit**

```bash
git add web/rust-toolchain.toml web/Cargo.toml web/Cargo.lock web/src/lib.rs web/src/main.rs .gitignore .dockerignore
git commit -m "build(web): Leptos 0.9.0-rc1 SPA 크레이트 골격 추가

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 1: 계약 fixture와 응답 타입

**Files:**
- Create: `spec/requests/spa_contract_fixtures_spec.rb`, `web/contract/*.json`(6개), `web/tests/contract.rs`, `web/src/types.rs`
- Modify: `web/src/lib.rs`

- [ ] **Step 1: fixture 생성 spec**

`spec/requests/spa_contract_fixtures_spec.rb`:

```ruby
# frozen_string_literal: true

require 'rails_helper'

# SPA 계약 fixture(web/contract/*.json)를 실제 API 응답으로 다시 만든다.
# 평소에는 건너뛴다. API 응답 모양을 바꾼 PR에서 실행해 fixture를 함께 커밋한다:
#   SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb
# 시각·id는 실행마다 달라진다. web/tests의 날짜 단언과 맞는지 확인한다.
RSpec.describe 'SPA 계약 fixture 생성', type: :request do
  fixtures :articles, :users, :sites, :fedipub_actors

  before { skip 'SPA_CONTRACT_WRITE=1일 때만 실행한다' unless ENV['SPA_CONTRACT_WRITE'] }

  def capture(name, path)
    get path, headers: { 'Accept' => 'application/json' }
    Rails.root.join('web/contract', "#{name}.json").write("#{JSON.pretty_generate(response.parsed_body)}\n")
  end

  it 'web/contract에 응답을 쓴다' do
    article = articles(:ruby_article)
    article.update_columns(summary_body: "## 성능 향상\n\nYJIT 개선")
    vector = Array.new(3072, 0.0).tap { |v| v[0] = 1.0 }
    article.update_column(:embedding, vector)
    articles(:youtube_ruby_talk).update_columns(embedding: vector, title_ko: '유사 기사')
    root = Post.create!(body: '<p>루트 댓글</p>', user: users(:john), article:, post_type: :comment)
    Post.create!(body: '<p>답글</p>', user: users(:jane), article:, post_type: :comment, parent: root)

    capture 'articles_index', '/api/v1/articles'
    capture 'article_show', "/api/v1/articles/#{article.slug}"
    capture 'article_similar', "/api/v1/articles/#{article.slug}/similar"
    capture 'article_posts', "/api/v1/articles/#{article.slug}/posts"
    capture 'meta_article', "/api/v1/meta?path=/articles/#{article.slug}"
    capture 'error_not_found', '/api/v1/articles/no-such-article'
  end
end
```

- [ ] **Step 2: fixture 생성**

Run:
```bash
mkdir -p web/contract
SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb
bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb
bin/rubocop spec/requests/spa_contract_fixtures_spec.rb
```
Expected: 첫 실행은 `1 example, 0 failures`이고 `web/contract/`에 JSON 6개가 생긴다. 두 번째(환경 변수 없음)는 `1 pending`이다. rubocop은 offense 없음.

생성된 파일은 아래와 같은 모양이어야 한다(시각·id·slug 값은 실행마다 다르다). 아래 값은 계획 작성 시 캡처한 것이다. Task 6의 브라우저 테스트가 `articles_index.json` 첫 기사의 `published_at` 날짜를 단언하므로, 생성 후 `web/contract/articles_index.json`의 첫 기사 `published_at` 날짜를 확인해 Task 6 Step 1의 기대값(`"2026년 11월 29일"`)을 그 날짜로 바꾼다.

`web/contract/articles_index.json`:

```json
{
  "articles": [
    {
      "slug": "ruby-3-4-features",
      "title": "Ruby 3.4 새로운 기능들",
      "title_ko": "Ruby 3.4의 놀라운 새 기능들",
      "url": "https://rubyweekly.com/ruby-3-4-features",
      "host": "rubyweekly.com",
      "is_related": true,
      "likers_count": 0,
      "posts_count": 2,
      "published_at": "2026-11-29T23:01:02.000+09:00",
      "created_at": "2026-12-01T23:01:03.011+09:00",
      "updated_at": "2026-12-01T23:01:03.011+09:00",
      "summary_key": [
        "Ruby 3.4의 주요 개선사항"
      ],
      "tags": [],
      "liked": false,
      "boosted": false,
      "boosts_count": 0
    },
    {
      "slug": "rails-8-0-release",
      "title": "레일스 8.0 출시 소식",
      "title_ko": "레일스 8.0의 새로운 변화들",
      "url": "https://weblog.rubyonrails.org/2024/rails-8-0-release",
      "host": "weblog.rubyonrails.org",
      "is_related": true,
      "likers_count": 0,
      "posts_count": 0,
      "published_at": "2026-11-28T23:01:02.000+09:00",
      "created_at": "2026-12-01T23:01:03.011+09:00",
      "updated_at": "2026-12-01T23:01:03.011+09:00",
      "summary_key": [
        "레일스 8.0 주요 변경사항"
      ],
      "tags": [],
      "liked": false,
      "boosted": false,
      "boosts_count": 0
    },
    {
      "slug": "dQw4w9WgXcQ",
      "title": "RubyConf 2024 키노트 발표",
      "title_ko": "유사 기사",
      "url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
      "host": "www.youtube.com",
      "is_related": true,
      "likers_count": 0,
      "posts_count": 0,
      "published_at": "2026-11-24T23:01:02.000+09:00",
      "created_at": "2026-12-01T23:01:03.011+09:00",
      "updated_at": "2026-12-01T23:01:03.011+09:00",
      "summary_key": null,
      "tags": [],
      "liked": false,
      "boosted": false,
      "boosts_count": 0
    }
  ],
  "pagination": {
    "page": null,
    "next_page": null,
    "limit": 15
  }
}
```

`web/contract/article_show.json`:

```json
{
  "article": {
    "slug": "ruby-3-4-features",
    "title": "Ruby 3.4 새로운 기능들",
    "title_ko": "Ruby 3.4의 놀라운 새 기능들",
    "url": "https://rubyweekly.com/ruby-3-4-features",
    "host": "rubyweekly.com",
    "is_related": true,
    "likers_count": 0,
    "posts_count": 2,
    "published_at": "2026-11-29T23:01:02.000+09:00",
    "created_at": "2026-12-01T23:01:03.011+09:00",
    "updated_at": "2026-12-01T23:01:03.011+09:00",
    "summary_key": [
      "Ruby 3.4의 주요 개선사항"
    ],
    "tags": [],
    "liked": false,
    "boosted": false,
    "boosts_count": 0,
    "display_title": "Ruby 3.4의 놀라운 새 기능들",
    "introduction": "Ruby 3.4가 출시되었습니다.",
    "body_html": "<h2>성능 향상</h2>\n<p>YJIT 개선</p>\n",
    "conclusion": "개발자들에게 많은 도움이 될 것입니다.",
    "thumbnail_url": null
  }
}
```

`web/contract/article_similar.json`:

```json
{
  "articles": [
    {
      "slug": "dQw4w9WgXcQ",
      "title": "RubyConf 2024 키노트 발표",
      "title_ko": "유사 기사",
      "url": "https://www.youtube.com/watch?v=dQw4w9WgXcQ",
      "host": "www.youtube.com",
      "is_related": true,
      "likers_count": 0,
      "posts_count": 0,
      "published_at": "2026-11-24T23:01:02.000+09:00",
      "created_at": "2026-12-01T23:01:03.011+09:00",
      "updated_at": "2026-12-01T23:01:03.011+09:00",
      "summary_key": null,
      "tags": [],
      "liked": false,
      "boosted": false,
      "boosts_count": 0
    }
  ]
}
```

`web/contract/article_posts.json`:

```json
{
  "posts": [
    {
      "id": 1,
      "slug": "r8juqhjz033lz30dwlmdfq",
      "body": "<p>루트 댓글</p>",
      "post_type": "comment",
      "status": "published",
      "created_at": "2026-12-01T23:01:03.316+09:00",
      "updated_at": "2026-12-01T23:01:03.414+09:00",
      "likes_count": 0,
      "boosts_count": 0,
      "liked": false,
      "boosted": false,
      "author_name": "존 도",
      "author_host": null,
      "author_avatar_url": null,
      "article_slug": "ruby-3-4-features",
      "parent_slug": null,
      "boosted_by": null,
      "media_attachments": [],
      "body_html": "<p>루트 댓글</p>",
      "depth": 0,
      "reply_url": "/posts/r8juqhjz033lz30dwlmdfq"
    },
    {
      "id": 2,
      "slug": "fsfgyd_mjuba6zfl8iqdja",
      "body": "<p>답글</p>",
      "post_type": "comment",
      "status": "published",
      "created_at": "2026-12-01T23:01:03.396+09:00",
      "updated_at": "2026-12-01T23:01:03.414+09:00",
      "likes_count": 0,
      "boosts_count": 0,
      "liked": false,
      "boosted": false,
      "author_name": "제인 스미스",
      "author_host": null,
      "author_avatar_url": null,
      "article_slug": "ruby-3-4-features",
      "parent_slug": "r8juqhjz033lz30dwlmdfq",
      "boosted_by": null,
      "media_attachments": [],
      "body_html": "<p>답글</p>",
      "depth": 1,
      "reply_url": null
    }
  ]
}
```

`web/contract/meta_article.json`:

```json
{
  "lang": "ko",
  "title": "Ruby 3.4의 놀라운 새 기능들",
  "description": "Ruby 3.4의 주요 개선사항",
  "keywords": null,
  "robots": "index, follow",
  "canonical": "http://www.example.com/articles/ruby-3-4-features",
  "og": {
    "type": "article",
    "image": null,
    "published_time": "2026-11-29T23:01:02+09:00",
    "modified_time": "2026-12-01T23:01:03+09:00"
  },
  "json_ld": [
    {
      "@context": "https://schema.org",
      "@type": "NewsArticle",
      "headline": "Ruby 3.4의 놀라운 새 기능들",
      "description": "Ruby 3.4의 주요 개선사항",
      "url": "http://www.example.com/articles/ruby-3-4-features",
      "datePublished": "2026-11-29T23:01:02+09:00",
      "dateModified": "2026-12-01T23:01:03+09:00",
      "inLanguage": "ko-KR",
      "isBasedOn": "https://rubyweekly.com/ruby-3-4-features",
      "translationOfWork": {
        "@type": "CreativeWork",
        "url": "https://rubyweekly.com/ruby-3-4-features"
      },
      "speakable": {
        "@type": "SpeakableSpecification",
        "cssSelector": [
          "h1",
          "#article-detail-body"
        ]
      },
      "author": {
        "@type": "NewsMediaOrganization",
        "name": "Ruby-News",
        "url": "https://ruby-news.dev",
        "logo": "https://ruby-news.dev/icon.png",
        "sameAs": [
          "https://ruby-news.dev/@bot",
          "https://ruby.social/@news_kr",
          "https://x.com/rubynewskr"
        ],
        "masthead": "https://ruby-news.dev/about"
      },
      "publisher": {
        "@type": "NewsMediaOrganization",
        "name": "Ruby-News",
        "url": "https://ruby-news.dev",
        "logo": "https://ruby-news.dev/icon.png",
        "sameAs": [
          "https://ruby-news.dev/@bot",
          "https://ruby.social/@news_kr",
          "https://x.com/rubynewskr"
        ],
        "masthead": "https://ruby-news.dev/about"
      }
    },
    {
      "@context": "https://schema.org",
      "@type": "BreadcrumbList",
      "itemListElement": [
        {
          "@type": "ListItem",
          "position": 1,
          "item": "http://www.example.com/",
          "name": "홈"
        },
        {
          "@type": "ListItem",
          "position": 2,
          "item": "http://www.example.com/articles",
          "name": "지난 글들"
        },
        {
          "@type": "ListItem",
          "position": 3,
          "name": "Ruby 3.4의 놀라운 새 기능들"
        }
      ]
    }
  ]
}
```

`web/contract/error_not_found.json`:

```json
{
  "error": "not_found"
}
```

- [ ] **Step 3: 실패하는 계약 테스트**

`web/tests/contract.rs`:

```rust
//! `contract/` fixture(백엔드 rswag 응답과 같은 모양)가 SPA 타입으로 읽히는지 확인한다.
//! shortcut: 실제 서버 응답과 fixture 사이의 드리프트는 감지하지 않는다. API를 바꾸는 PR에서 fixture도 함께 고친다.

use news_spa::types::{ArticleEnvelope, ArticlesPage, Comments, ErrorBody, Meta, SimilarArticles};

fn fixture<T: serde::de::DeserializeOwned>(json: &str) -> T {
    serde_json::from_str(json).expect("fixture must match SPA types")
}

#[test]
fn articles_index_fixture() {
    let page: ArticlesPage = fixture(include_str!("../contract/articles_index.json"));
    assert!(!page.articles.is_empty());
    assert_eq!(page.pagination.next_page, None);
}

#[test]
fn article_show_fixture() {
    let envelope: ArticleEnvelope = fixture(include_str!("../contract/article_show.json"));
    assert_eq!(envelope.article.base.slug, "ruby-3-4-features");
    assert!(envelope.article.body_html.unwrap().contains("<h2>"));
}

#[test]
fn article_similar_fixture() {
    let similar: SimilarArticles = fixture(include_str!("../contract/article_similar.json"));
    assert!(
        similar
            .articles
            .iter()
            .all(|a| a.slug != "ruby-3-4-features")
    );
}

#[test]
fn article_posts_fixture() {
    let comments: Comments = fixture(include_str!("../contract/article_posts.json"));
    let depths: Vec<u8> = comments.posts.iter().map(|c| c.depth).collect();
    assert_eq!(depths, vec![0, 1]);
    assert!(comments.posts[0].reply_url.is_some());
    assert!(comments.posts[1].reply_url.is_none());
}

#[test]
fn meta_fixture() {
    let meta: Meta = fixture(include_str!("../contract/meta_article.json"));
    assert_eq!(meta.lang, "ko");
    assert_eq!(meta.robots, "index, follow");
}

#[test]
fn error_fixture() {
    let error: ErrorBody = fixture(include_str!("../contract/error_not_found.json"));
    assert_eq!(error.error, "not_found");
}
```

Run: `cd web && cargo test --test contract`
Expected: 컴파일 실패 — `unresolved import news_spa::types`

- [ ] **Step 4: 응답 타입**

`web/src/types.rs`:

```rust
//! API 계약(`swagger/v1/swagger.yaml`) 응답 타입. 계약에 없는 필드는 무시한다.

use serde::Deserialize;

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Article {
    pub slug: String,
    pub title: Option<String>,
    pub title_ko: Option<String>,
    pub url: Option<String>,
    pub host: Option<String>,
    pub likers_count: u32,
    pub posts_count: u32,
    pub boosts_count: u32,
    pub published_at: Option<String>,
    pub created_at: String,
    pub summary_key: Option<Vec<String>>,
    pub tags: Vec<String>,
    pub liked: bool,
    pub boosted: bool,
}

impl Article {
    /// 목록 API에는 로케일별 표시 제목이 없어 한국어 제목, 원제 순으로 고른다.
    pub fn list_title(&self) -> &str {
        self.title_ko
            .as_deref()
            .or(self.title.as_deref())
            .unwrap_or_default()
    }

    /// 발행일이 없으면 등록일을 쓴다.
    pub fn date(&self) -> &str {
        self.published_at.as_deref().unwrap_or(&self.created_at)
    }
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct ArticleDetail {
    #[serde(flatten)]
    pub base: Article,
    pub display_title: String,
    pub introduction: Option<String>,
    pub body_html: Option<String>,
    pub conclusion: Option<String>,
    pub thumbnail_url: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Pagination {
    pub next_page: Option<String>,
    pub limit: u32,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct ArticlesPage {
    pub articles: Vec<Article>,
    pub pagination: Pagination,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct ArticleEnvelope {
    pub article: ArticleDetail,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct SimilarArticles {
    pub articles: Vec<Article>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Comment {
    pub id: u64,
    pub body_html: String,
    pub created_at: String,
    pub likes_count: u32,
    pub liked: bool,
    pub author_name: Option<String>,
    pub author_host: Option<String>,
    pub author_avatar_url: Option<String>,
    pub depth: u8,
    pub reply_url: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Comments {
    pub posts: Vec<Comment>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Meta {
    pub lang: String,
    pub title: String,
    pub description: Option<String>,
    pub robots: String,
    pub canonical: String,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct ErrorBody {
    pub error: String,
}

/// 좋아요·부스트 생성/삭제 응답. 두 엔드포인트는 필드 이름만 다르다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct ReactionState {
    #[serde(alias = "liked", alias = "boosted")]
    pub active: bool,
    #[serde(alias = "likes_count", alias = "boosts_count")]
    pub count: u32,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_like_and_boost_responses_as_one_state() {
        let like: ReactionState = serde_json::from_str(
            r#"{"likeable_type":"Article","likeable_slug":"a","liked":true,"likes_count":3}"#,
        )
        .unwrap();
        let boost: ReactionState = serde_json::from_str(
            r#"{"boostable_type":"Article","boostable_slug":"a","boosted":false,"boosts_count":0}"#,
        )
        .unwrap();
        assert_eq!(
            like,
            ReactionState {
                active: true,
                count: 3
            }
        );
        assert_eq!(
            boost,
            ReactionState {
                active: false,
                count: 0
            }
        );
    }

    #[test]
    fn list_title_prefers_korean_title() {
        let mut article: Article =
            serde_json::from_str(include_str!("../contract/articles_index.json"))
                .map(|page: ArticlesPage| page.articles[0].clone())
                .unwrap();
        assert_eq!(article.list_title(), "Ruby 3.4의 놀라운 새 기능들");
        article.title_ko = None;
        assert_eq!(article.list_title(), "Ruby 3.4 새로운 기능들");
    }
}
```

`web/src/lib.rs`에 추가한다.

```rust
pub mod types;
```

- [ ] **Step 5: 통과 확인**

Run: `cd web && cargo test`
Expected: `tests/contract.rs` 6개, `types` 단위 테스트 2개 통과

- [ ] **Step 6: Commit**

```bash
git add spec/requests/spa_contract_fixtures_spec.rb web/contract web/tests/contract.rs web/src/types.rs web/src/lib.rs
git commit -m "feat(web): API 응답 타입과 실제 응답 기반 계약 fixture 추가

fixture는 SPA_CONTRACT_WRITE=1 spec으로 실제 API 응답을 캡처해 만든다.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 2: API 클라이언트 (`api.rs`)

**Files:**
- Create: `web/src/api.rs`
- Modify: `web/src/lib.rs`

- [ ] **Step 1: 실패하는 테스트**

`web/src/api.rs`를 아래 테스트 모듈만으로 만들고 `web/src/lib.rs`에 `pub mod api;`를 추가한다.

```rust
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn maps_status_codes_to_errors() {
        assert_eq!(ApiError::from_response(401, ""), ApiError::Unauthorized);
        assert_eq!(
            ApiError::from_response(404, r#"{"error":"not_found"}"#),
            ApiError::NotFound
        );
        assert_eq!(
            ApiError::from_response(422, r#"{"error":"invalid"}"#),
            ApiError::Status(422, Some("invalid".into()))
        );
        assert_eq!(
            ApiError::from_response(500, "<html>"),
            ApiError::Status(500, None)
        );
    }

    #[test]
    fn joins_api_base_and_path() {
        assert_eq!(api_url("/api/v1/", "/articles"), "/api/v1/articles");
        assert_eq!(api_url("/api/v1", "/articles"), "/api/v1/articles");
    }

    #[test]
    fn builds_login_url_with_encoded_return_to() {
        assert_eq!(
            login_redirect_url("/login", "/articles/a-b?x=1#c"),
            "/login?return_to=%2Farticles%2Fa-b%3Fx%3D1%23c"
        );
        assert_eq!(
            login_redirect_url("/login?locale=ja", "/tag/루비"),
            "/login?locale=ja&return_to=%2Ftag%2F%EB%A3%A8%EB%B9%84"
        );
    }
}
```

- [ ] **Step 2: 실패 확인**

Run: `cd web && cargo test api::`
Expected: 컴파일 실패 — `cannot find type ApiError`, `cannot find function api_url` 등

- [ ] **Step 3: 구현**

테스트 모듈 위에 구현을 넣는다. 최종 `web/src/api.rs`의 테스트 모듈 앞부분은 다음과 같다.

```rust
//! 같은 출처 `/api/v1` 호출. 인증은 브라우저가 보내는 HttpOnly 세션 쿠키가 맡는다.

use gloo_net::http::{Request, RequestBuilder};
use serde::de::DeserializeOwned;

use crate::types::ErrorBody;

#[derive(Clone, Debug, PartialEq)]
pub enum ApiError {
    Unauthorized,
    NotFound,
    Status(u16, Option<String>),
    Network(String),
    Decode(String),
}

impl ApiError {
    /// 실패 응답을 계약의 `{ "error": "<code>" }` 형식으로 해석한다.
    pub fn from_response(status: u16, body: &str) -> Self {
        match status {
            401 => Self::Unauthorized,
            404 => Self::NotFound,
            _ => Self::Status(
                status,
                serde_json::from_str::<ErrorBody>(body)
                    .ok()
                    .map(|b| b.error),
            ),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Method {
    Post,
    Delete,
}

pub fn api_url(api_base: &str, path: &str) -> String {
    format!("{}{}", api_base.trim_end_matches('/'), path)
}

/// URL 쿼리 값으로 쓰도록 비예약 문자(RFC 3986) 외를 퍼센트 인코딩한다.
pub fn encode_component(value: &str) -> String {
    value
        .bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                (b as char).to_string()
            }
            _ => format!("%{b:02X}"),
        })
        .collect()
}

/// 로그인 후 돌아올 위치(경로·쿼리·프래그먼트)를 `return_to` 하나로 담는다.
pub fn login_redirect_url(login_url: &str, return_to: &str) -> String {
    let separator = if login_url.contains('?') { '&' } else { '?' };
    format!(
        "{login_url}{separator}return_to={}",
        encode_component(return_to)
    )
}

/// 401을 받은 뒤 로그인 화면으로 전체 페이지를 이동한다.
pub fn redirect_to_login(login_url: &str) {
    let window = web_sys::window().expect("window");
    let location = window.location();
    let return_to = format!(
        "{}{}{}",
        location.pathname().unwrap_or_default(),
        location.search().unwrap_or_default(),
        location.hash().unwrap_or_default()
    );
    let _ = location.assign(&login_redirect_url(login_url, &return_to));
}

pub async fn get<T: DeserializeOwned>(api_base: &str, path: &str) -> Result<T, ApiError> {
    send_request(Request::get(&api_url(api_base, path))).await
}

/// 쿠키 인증 쓰기 요청은 본문이 없어도 JSON Content-Type을 보낸다(없으면 서버가 CSRF로 422).
pub async fn send<T: DeserializeOwned>(
    method: Method,
    api_base: &str,
    path: &str,
) -> Result<T, ApiError> {
    let url = api_url(api_base, path);
    let builder = match method {
        Method::Post => Request::post(&url),
        Method::Delete => Request::delete(&url),
    };
    send_request(builder.header("Content-Type", "application/json")).await
}

async fn send_request<T: DeserializeOwned>(builder: RequestBuilder) -> Result<T, ApiError> {
    let response = builder
        .header("Accept", "application/json")
        .send()
        .await
        .map_err(|e| ApiError::Network(e.to_string()))?;
    if !response.ok() {
        let body = response.text().await.unwrap_or_default();
        return Err(ApiError::from_response(response.status(), &body));
    }
    response
        .json::<T>()
        .await
        .map_err(|e| ApiError::Decode(e.to_string()))
}
```

- [ ] **Step 4: 통과 확인**

Run: `cd web && cargo test api:: && cargo check --target wasm32-unknown-unknown`
Expected: 3개 통과, wasm 빌드 `Finished`

- [ ] **Step 5: Commit**

```bash
git add web/src/api.rs web/src/lib.rs
git commit -m "feat(web): 같은 출처 API 클라이언트와 오류 매핑·로그인 이동 추가

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 3: 런타임 설정 (`config.rs`)

**Files:**
- Create: `web/src/config.rs`
- Modify: `web/src/lib.rs`

- [ ] **Step 1: 실패하는 테스트**

`web/src/config.rs`를 아래 테스트 모듈만으로 만들고 `web/src/lib.rs`에 `pub mod config;`를 추가한다.

```rust
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_config_with_optional_fields() {
        let config = Config::parse(
            r#"{"service_name":"Ruby-News","logo_url":null,"login_url":"/login","api_base":"/api/v1"}"#,
        )
        .unwrap();
        assert_eq!(config.service_name, "Ruby-News");
        assert_eq!(config.login_url, "/login");
        assert_eq!(config.tokens_css, None);
    }

    #[test]
    fn rejects_config_without_required_fields() {
        assert!(Config::parse(r#"{"service_name":"x"}"#).is_err());
    }
}
```

- [ ] **Step 2: 실패 확인**

Run: `cd web && cargo test config::`
Expected: 컴파일 실패 — `cannot find type Config`

- [ ] **Step 3: 구현** (테스트 모듈 위)

```rust
//! 배포별 런타임 설정. 셸과 같은 출처의 `/spa-assets/config.json`에서 읽는다.

use serde::Deserialize;

pub const CONFIG_PATH: &str = "/spa-assets/config.json";

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Config {
    pub service_name: String,
    pub logo_url: Option<String>,
    pub login_url: String,
    pub api_base: String,
    /// 서비스 브랜드 토큰 override 스타일시트. 없으면 기본 토큰만 쓴다.
    #[serde(default)]
    pub tokens_css: Option<String>,
}

impl Config {
    pub fn parse(json: &str) -> Result<Self, String> {
        serde_json::from_str(json).map_err(|e| format!("config.json: {e}"))
    }

    pub async fn load() -> Result<Self, String> {
        let response = gloo_net::http::Request::get(CONFIG_PATH)
            .send()
            .await
            .map_err(|e| e.to_string())?;
        if !response.ok() {
            return Err(format!("config.json: HTTP {}", response.status()));
        }
        Self::parse(&response.text().await.map_err(|e| e.to_string())?)
    }
}
```

- [ ] **Step 4: 통과 확인**

Run: `cd web && cargo test config::`
Expected: 2개 통과

- [ ] **Step 5: Commit**

```bash
git add web/src/config.rs web/src/lib.rs
git commit -m "feat(web): 배포별 런타임 설정(config.json) 로드 추가

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: i18n과 날짜 포맷

**Files:**
- Create: `web/src/i18n.rs`, `web/locales/ko.json`, `web/locales/ja.json`
- Modify: `web/src/lib.rs`

SPA의 UI 문구는 `web/locales/*.json`이 원본이다(스펙 "UI 문구 소유권"). 키는 점으로 구분한 평평한 JSON이고, `%{name}` 자리 표시를 쓴다.

- [ ] **Step 1: 문구 파일**

`web/locales/ko.json`:

```json
{
  "date_format": "%{y}년 %{m}월 %{d}일",
  "skip_to_content": "본문으로 건너뛰기",
  "nav.aria_label": "주 네비게이션",
  "nav.home": "홈",
  "nav.past_articles": "지난 글",
  "nav.other_news": "그 밖의 뉴스",
  "theme.to_dark": "다크 모드로 전환",
  "theme.to_light": "라이트 모드로 전환",
  "loading": "로딩 중...",
  "load_more": "더 보기",
  "error.generic": "내용을 불러오지 못했습니다. 잠시 후 다시 시도해 주세요.",
  "error.not_found": "찾을 수 없는 페이지입니다.",
  "articles.index.heading": "지난 글들",
  "articles.others.heading": "그 밖의 뉴스",
  "articles.tagged.heading": "#%{tag} 태그 글",
  "articles.empty": "글이 없습니다.",
  "articles.reactions": "좋아요 %{likes}, 부스트 %{boosts}, 댓글 %{comments}",
  "show.ai_summary": "AI 요약",
  "show.intro_heading": "도입",
  "show.conclusion_heading": "결론",
  "show.read_original": "원문 보기",
  "show.like": "좋아요",
  "show.boost": "부스트",
  "show.similar_heading": "관련 글들",
  "show.comments_heading": "댓글",
  "show.no_comments": "아직 댓글이 없습니다.",
  "show.reply": "답글"
}
```

`web/locales/ja.json`:

```json
{
  "date_format": "%{y}年%{m}月%{d}日",
  "skip_to_content": "本文へスキップ",
  "nav.aria_label": "メインナビゲーション",
  "nav.home": "ホーム",
  "nav.past_articles": "過去の記事",
  "nav.other_news": "その他のニュース",
  "theme.to_dark": "ダークモードに切り替え",
  "theme.to_light": "ライトモードに切り替え",
  "loading": "読み込み中...",
  "load_more": "もっと見る",
  "error.generic": "読み込めませんでした。しばらくしてからもう一度お試しください。",
  "error.not_found": "ページが見つかりません。",
  "articles.index.heading": "過去の記事",
  "articles.others.heading": "その他のニュース",
  "articles.tagged.heading": "#%{tag} の記事",
  "articles.empty": "記事がありません。",
  "articles.reactions": "いいね %{likes}、ブースト %{boosts}、コメント %{comments}",
  "show.ai_summary": "AI要約",
  "show.intro_heading": "はじめに",
  "show.conclusion_heading": "まとめ",
  "show.read_original": "元記事を読む",
  "show.like": "いいね",
  "show.boost": "ブースト",
  "show.similar_heading": "関連記事",
  "show.comments_heading": "コメント",
  "show.no_comments": "まだコメントはありません。",
  "show.reply": "返信"
}
```

- [ ] **Step 2: 실패하는 테스트**

`web/src/i18n.rs`를 아래 테스트 모듈만으로 만들고 `web/src/lib.rs`에 `pub mod i18n;`을 추가한다.

```rust
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn picks_locale_from_html_lang() {
        assert_eq!(Locale::from_lang("ja"), Locale::Ja);
        assert_eq!(Locale::from_lang("ja-JP"), Locale::Ja);
        assert_eq!(Locale::from_lang("ko"), Locale::Ko);
        assert_eq!(Locale::from_lang(""), Locale::Ko);
    }

    #[test]
    fn looks_up_and_interpolates_messages() {
        let ko = I18n::new(Locale::Ko);
        assert_eq!(ko.t("nav.past_articles"), "지난 글");
        assert_eq!(
            ko.t_with("articles.tagged.heading", &[("tag", "ruby")]),
            "#ruby 태그 글"
        );
        assert_eq!(ko.t("no.such.key"), "no.such.key");
    }

    #[test]
    fn formats_dates_per_locale() {
        let date = "2026-11-29T23:01:02.000+09:00";
        assert_eq!(I18n::new(Locale::Ko).format_date(date), "2026년 11월 29일");
        assert_eq!(I18n::new(Locale::Ja).format_date(date), "2026年11月29日");
        assert_eq!(I18n::new(Locale::Ko).format_date("bad"), "bad");
    }

    #[test]
    fn ko_and_ja_have_the_same_keys() {
        let mut ko: Vec<_> = I18n::new(Locale::Ko).messages.into_keys().collect();
        let mut ja: Vec<_> = I18n::new(Locale::Ja).messages.into_keys().collect();
        ko.sort();
        ja.sort();
        assert_eq!(ko, ja);
    }
}
```

Run: `cd web && cargo test i18n::`
Expected: 컴파일 실패 — `cannot find type Locale`

- [ ] **Step 3: 구현** (테스트 모듈 위)

```rust
//! UI 문구와 날짜 포맷. 로케일은 셸이 정한 `<html lang>`을 따른다(백엔드가 콘텐츠 로케일을 정한다).

use std::collections::HashMap;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Locale {
    Ko,
    Ja,
}

impl Locale {
    pub fn from_lang(lang: &str) -> Self {
        if lang.to_ascii_lowercase().starts_with("ja") {
            Self::Ja
        } else {
            Self::Ko
        }
    }

    pub fn from_document() -> Self {
        let lang = web_sys::window()
            .and_then(|w| w.document())
            .and_then(|d| d.document_element())
            .and_then(|e| e.get_attribute("lang"))
            .unwrap_or_default();
        Self::from_lang(&lang)
    }
}

#[derive(Clone, Debug)]
pub struct I18n {
    messages: HashMap<String, String>,
}

impl I18n {
    pub fn new(locale: Locale) -> Self {
        let source = match locale {
            Locale::Ko => include_str!("../locales/ko.json"),
            Locale::Ja => include_str!("../locales/ja.json"),
        };
        Self {
            messages: serde_json::from_str(source).expect("locales json"),
        }
    }

    /// 없는 키는 키 자체를 돌려줘 화면에서 누락이 드러나게 한다.
    pub fn t(&self, key: &str) -> String {
        self.messages
            .get(key)
            .cloned()
            .unwrap_or_else(|| key.to_string())
    }

    /// `%{name}` 자리 표시를 값으로 바꾼다.
    pub fn t_with(&self, key: &str, vars: &[(&str, &str)]) -> String {
        vars.iter().fold(self.t(key), |text, (name, value)| {
            text.replace(&format!("%{{{name}}}"), value)
        })
    }

    /// ISO8601 날짜의 날짜 부분을 로케일 형식으로 쓴다.
    /// shortcut: 서버가 내려준 시간대(Asia/Seoul)의 날짜를 그대로 쓴다. 사용자 시간대 표시가 필요해지면 바꾼다.
    pub fn format_date(&self, iso8601: &str) -> String {
        let mut parts = iso8601.get(..10).unwrap_or_default().split('-');
        match (parts.next(), parts.next(), parts.next()) {
            (Some(y), Some(m), Some(d)) if y.len() == 4 && m.len() == 2 && d.len() == 2 => {
                self.t_with("date_format", &[("y", y), ("m", m), ("d", d)])
            }
            _ => iso8601.to_string(),
        }
    }
}
```

- [ ] **Step 4: 통과 확인**

Run: `cd web && cargo test i18n::`
Expected: 4개 통과

- [ ] **Step 5: Commit**

```bash
git add web/src/i18n.rs web/locales web/src/lib.rs
git commit -m "feat(web): ko/ja UI 문구와 html lang 기반 로케일·날짜 포맷 추가

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: meta 동기화 (`meta.rs`)

**Files:**
- Create: `web/src/meta.rs`
- Modify: `web/src/lib.rs`

첫 화면의 `<head>`는 셸 서빙 쪽(1단계-C)이 meta 계약으로 렌더링한다. SPA는 클라이언트 라우팅으로 경로가 바뀔 때만 제목과 설명을 갱신한다.

- [ ] **Step 1: 실패하는 테스트**

`web/src/meta.rs`를 아래 테스트 모듈만으로 만들고 `web/src/lib.rs`에 `pub mod meta;`를 추가한다.

```rust
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn encodes_the_spa_path_as_query_value() {
        assert_eq!(
            meta_path("/tag/ruby on rails"),
            "/meta?path=%2Ftag%2Fruby%20on%20rails"
        );
    }
}
```

Run: `cd web && cargo test meta::`
Expected: 컴파일 실패 — `cannot find function meta_path`

- [ ] **Step 2: 구현** (테스트 모듈 위)

```rust
//! 클라이언트 라우팅으로 경로가 바뀌면 meta 계약(`GET /meta?path=`)으로 문서 제목과 설명을 갱신한다.
//! 첫 화면의 `<head>`는 셸 서빙 쪽이 같은 계약으로 렌더링한다.

use std::sync::Arc;

use leptos::prelude::*;
use leptos::task::spawn_local;
use leptos_router::hooks::use_location;

use crate::api;
use crate::config::Config;
use crate::types::Meta;

pub fn meta_path(pathname: &str) -> String {
    format!("/meta?path={}", api::encode_component(pathname))
}

pub fn apply(meta: &Meta) {
    let Some(document) = web_sys::window().and_then(|w| w.document()) else {
        return;
    };
    document.set_title(&meta.title);
    if let Ok(Some(tag)) = document.query_selector(r#"meta[name="description"]"#) {
        let _ = tag.set_attribute("content", meta.description.as_deref().unwrap_or_default());
    }
}

#[component]
pub fn MetaSync() -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let location = use_location();
    Effect::new(move |_| {
        let path = meta_path(&location.pathname.get());
        let api_base = config.api_base.clone();
        spawn_local(async move {
            if let Ok(meta) = api::get::<Meta>(&api_base, &path).await {
                apply(&meta);
            }
        });
    });
}
```

- [ ] **Step 3: 통과 확인**

Run: `cd web && cargo test meta:: && cargo check --target wasm32-unknown-unknown`
Expected: 1개 통과, wasm 빌드 `Finished`

- [ ] **Step 4: Commit**

```bash
git add web/src/meta.rs web/src/lib.rs
git commit -m "feat(web): 경로 변경 시 meta 계약으로 문서 제목·설명 갱신

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: 핵심 컴포넌트와 브라우저 테스트

**Files:**
- Create: `web/tests/web.rs`, `web/src/components/mod.rs`, `web/src/components/icon.rs`, `web/src/components/article_card.rs`, `web/src/components/comment_tree.rs`, `web/src/components/like_boost_buttons.rs`, `web/src/components/load_more.rs`
- Modify: `web/src/lib.rs`

스타일은 `DESIGN.md` §4(Article Card, AI Summary Box, Article Actions, Radius Mapping)와 §9(포커스 링, 44px 터치 영역)를 따른다. 색은 시맨틱 토큰 클래스만 쓴다. `body_html`은 서버가 sanitize한 HTML이라는 계약이 있으므로 `inner_html`로 넣는다.

- [ ] **Step 1: 실패하는 브라우저 테스트**

`web/tests/web.rs`(날짜 기대값은 Task 1 Step 2에서 확인한 fixture 날짜로 맞춘다):

```rust
//! 핵심 컴포넌트를 실제 DOM에 그려 확인한다. 실행: `wasm-pack test --headless --chrome`.
#![cfg(target_arch = "wasm32")]

use std::sync::Arc;

use leptos::prelude::*;
use news_spa::components::article_card::ArticleCard;
use news_spa::components::comment_tree::CommentList;
use news_spa::components::like_boost_buttons::ArticleActions;
use news_spa::config::Config;
use news_spa::i18n::{I18n, Locale};
use news_spa::types::{ArticlesPage, Comments};
use wasm_bindgen::JsCast;
use wasm_bindgen_test::*;

wasm_bindgen_test_configure!(run_in_browser);

/// 컴포넌트를 새 컨테이너에 마운트하고 그 컨테이너를 돌려준다.
fn render<F, V>(view: F) -> web_sys::HtmlElement
where
    F: FnOnce() -> V + 'static,
    V: IntoView + 'static,
{
    let document = document();
    let container: web_sys::HtmlElement =
        document.create_element("section").unwrap().unchecked_into();
    document.body().unwrap().append_child(&container).unwrap();
    let config = Config::parse(
        r#"{"service_name":"Ruby-News","logo_url":null,"login_url":"/login","api_base":"/api/v1"}"#,
    )
    .unwrap();
    leptos::mount::mount_to(container.clone(), move || {
        provide_context(Arc::new(I18n::new(Locale::Ko)));
        provide_context(Arc::new(config));
        view()
    })
    .forget();
    container
}

fn first_article() -> news_spa::types::Article {
    let page: ArticlesPage =
        serde_json::from_str(include_str!("../contract/articles_index.json")).unwrap();
    page.articles[0].clone()
}

#[wasm_bindgen_test]
fn article_card_links_title_to_detail_and_formats_date() {
    let article = first_article();
    let container = render(move || view! { <ArticleCard article /> });

    let link = container.query_selector("h2 a").unwrap().unwrap();
    assert_eq!(
        link.get_attribute("href").as_deref(),
        Some("/articles/ruby-3-4-features")
    );
    assert_eq!(
        link.text_content().as_deref(),
        Some("Ruby 3.4의 놀라운 새 기능들")
    );
    let time = container.query_selector("time").unwrap().unwrap();
    assert_eq!(time.text_content().as_deref(), Some("2026년 11월 29일"));
}

#[wasm_bindgen_test]
fn comment_list_indents_replies_and_links_only_root_replies() {
    let comments: Comments =
        serde_json::from_str(include_str!("../contract/article_posts.json")).unwrap();
    let container = render(move || view! { <CommentList comments=comments.posts /> });

    let items = container.query_selector_all("li[data-depth]").unwrap();
    assert_eq!(items.length(), 2);
    let reply: web_sys::Element = items.item(1).unwrap().unchecked_into();
    assert!(reply.class_name().contains("ml-6"));
    let reply_links = container.query_selector_all("a[rel=external]").unwrap();
    assert_eq!(reply_links.length(), 1);
}

#[wasm_bindgen_test]
fn article_actions_expose_pressed_state() {
    let container = render(|| {
        view! {
            <ArticleActions
                slug="ruby-3-4-features".to_string()
                original_url=Some("https://example.com/a".to_string())
                liked=true
                likes_count=3
                boosted=false
                boosts_count=0
            />
        }
    });

    let buttons = container
        .query_selector_all("button[aria-pressed]")
        .unwrap();
    assert_eq!(buttons.length(), 2);
    let like: web_sys::Element = buttons.item(0).unwrap().unchecked_into();
    assert_eq!(like.get_attribute("aria-pressed").as_deref(), Some("true"));
    assert!(like.text_content().unwrap().contains('3'));
    let original = container
        .query_selector("a[target=_blank]")
        .unwrap()
        .unwrap();
    assert_eq!(
        original.get_attribute("href").as_deref(),
        Some("https://example.com/a")
    );
}
```

- [ ] **Step 2: 실패 확인**

Run: `cd web && wasm-pack test --headless --chrome --test web`
Expected: 컴파일 실패 — `unresolved import news_spa::components`

- [ ] **Step 3: 아이콘**

`web/src/components/icon.rs`:

```rust
//! Heroicons v2 outline(24px) 경로. 장식용이므로 스크린 리더에서 숨긴다.

use leptos::prelude::*;

pub const HEART: &str = "M21 8.25c0-2.485-2.099-4.5-4.688-4.5-1.935 0-3.597 1.126-4.312 2.733-.715-1.607-2.377-2.733-4.313-2.733C5.1 3.75 3 5.765 3 8.25c0 7.22 9 12 9 12s9-4.78 9-12Z";
pub const ARROW_PATH: &str = "M16.023 9.348h4.992v-.001M2.985 19.644v-4.992m0 0h4.992m-4.993 0 3.181 3.183a8.25 8.25 0 0 0 13.803-3.7M4.031 9.865a8.25 8.25 0 0 1 13.803-3.7l3.181 3.182m0-4.991v4.99";
pub const CHAT_BUBBLE: &str = "M2.25 12.76c0 1.6 1.123 2.994 2.707 3.227 1.087.16 2.185.283 3.293.369V21l4.076-4.076a1.526 1.526 0 0 1 1.037-.443 48.282 48.282 0 0 0 5.68-.494c1.584-.233 2.707-1.626 2.707-3.228V6.741c0-1.602-1.123-2.995-2.707-3.228A48.394 48.394 0 0 0 12 3c-2.392 0-4.744.175-7.043.513C3.373 3.746 2.25 5.14 2.25 6.741v6.018Z";
pub const ARROW_TOP_RIGHT: &str = "M13.5 6H5.25A2.25 2.25 0 0 0 3 8.25v10.5A2.25 2.25 0 0 0 5.25 21h10.5A2.25 2.25 0 0 0 18 18.75V10.5m-10.5 6L21 3m0 0h-5.25M21 3v5.25";
pub const MOON: &str = "M21.752 15.002A9.72 9.72 0 0 1 18 15.75c-5.385 0-9.75-4.365-9.75-9.75 0-1.33.266-2.597.748-3.752A9.753 9.753 0 0 0 3 11.25C3 16.635 7.365 21 12.75 21a9.753 9.753 0 0 0 9.002-5.998Z";
pub const SUN: &str = "M12 3v2.25m6.364.386-1.591 1.591M21 12h-2.25m-.386 6.364-1.591-1.591M12 18.75V21m-4.773-4.227-1.591 1.591M5.25 12H3m4.227-4.773L5.636 5.636M15.75 12a3.75 3.75 0 1 1-7.5 0 3.75 3.75 0 0 1 7.5 0Z";

#[component]
pub fn Icon(path: &'static str, #[prop(default = "size-4")] class: &'static str) -> impl IntoView {
    view! {
        <svg
            class=class
            aria-hidden="true"
            xmlns="http://www.w3.org/2000/svg"
            fill="none"
            viewBox="0 0 24 24"
            stroke-width="1.5"
            stroke="currentColor"
        >
            <path stroke-linecap="round" stroke-linejoin="round" d=path></path>
        </svg>
    }
}
```

- [ ] **Step 4: 기사 카드**

`web/src/components/article_card.rs`:

```rust
//! 목록 카드. 위계: 출처·시간 → 제목 → 요약 → 태그·반응 수 (DESIGN.md §4 Article Card).

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::encode_component;
use crate::components::icon::{ARROW_PATH, CHAT_BUBBLE, HEART, Icon};
use crate::i18n::I18n;
use crate::types::Article;

/// 카드 요약은 핵심 항목 앞쪽 두 개만 보인다.
pub fn summary_lines(article: &Article) -> Vec<String> {
    article
        .summary_key
        .iter()
        .flatten()
        .take(2)
        .cloned()
        .collect()
}

#[component]
pub fn ArticleCard(article: Article) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let href = format!("/articles/{}", encode_component(&article.slug));
    let date = article.date().to_string();
    let reactions = i18n.t_with(
        "articles.reactions",
        &[
            ("likes", &article.likers_count.to_string()),
            ("boosts", &article.boosts_count.to_string()),
            ("comments", &article.posts_count.to_string()),
        ],
    );
    let summary = summary_lines(&article);
    let tags = article.tags.clone();

    view! {
        <article class="relative bg-surface-elevated rounded-xl p-4 md:p-5 border border-border-strong dark:border-transparent">
            <p class="text-xs text-content-muted">
                {article.host.clone().unwrap_or_default()}
                " · "
                <time datetime=date.clone()>{i18n.format_date(&date)}</time>
            </p>
            <h2 class="mt-1 text-base md:text-lg font-bold text-content">
                // 제목 링크가 카드 전체를 덮는다. 태그 링크는 z-10으로 그 위에 둔다.
                <a
                    href=href
                    class="after:absolute after:inset-0 after:rounded-xl focus-visible:outline-none focus-visible:after:ring-2 focus-visible:after:ring-brand"
                >
                    {article.list_title().to_string()}
                </a>
            </h2>
            <Show when={
                let empty = summary.is_empty();
                move || !empty
            }>
                <ul class="mt-2 space-y-1 text-sm leading-relaxed text-content-secondary">
                    {summary.clone().into_iter().map(|line| view! { <li class="line-clamp-2">{line}</li> }).collect_view()}
                </ul>
            </Show>
            <div class="mt-3 flex items-center justify-between gap-3 text-xs text-content-muted">
                <ul class="flex flex-wrap gap-2">
                    {tags
                        .into_iter()
                        .map(|tag| {
                            let href = format!("/tag/{}", encode_component(&tag));
                            view! {
                                <li>
                                    <a href=href class="relative z-10 hover:text-link-hover">
                                        "#"{tag}
                                    </a>
                                </li>
                            }
                        })
                        .collect_view()}
                </ul>
                <p class="flex shrink-0 items-center gap-3" aria-label=reactions>
                    <span class="flex items-center gap-1" aria-hidden="true">
                        <Icon path=HEART />
                        {article.likers_count}
                    </span>
                    <span class="flex items-center gap-1" aria-hidden="true">
                        <Icon path=ARROW_PATH />
                        {article.boosts_count}
                    </span>
                    <span class="flex items-center gap-1" aria-hidden="true">
                        <Icon path=CHAT_BUBBLE />
                        {article.posts_count}
                    </span>
                </p>
            </div>
        </article>
    }
}
```

- [ ] **Step 5: 댓글 목록**

`web/src/components/comment_tree.rs`:

```rust
//! 기사 댓글. API가 표시 순서대로 평탄화한 목록과 depth를 주므로 들여쓰기만 정한다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::components::icon::{HEART, Icon};
use crate::i18n::I18n;
use crate::types::Comment;

/// depth 0은 루트, 1 이상은 답글이다(서버가 깊이 상한을 정한다).
pub fn indent_class(depth: u8) -> &'static str {
    if depth == 0 {
        ""
    } else {
        "ml-6 md:ml-10 border-l-2 border-border-strong pl-4"
    }
}

#[component]
pub fn CommentList(comments: Vec<Comment>) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    if comments.is_empty() {
        return view! { <p class="text-sm text-content-muted">{i18n.t("show.no_comments")}</p> }
            .into_any();
    }
    view! {
        <ol class="space-y-3">
            {comments
                .into_iter()
                .map(|comment| view! { <CommentItem comment /> })
                .collect_view()}
        </ol>
    }
    .into_any()
}

#[component]
fn CommentItem(comment: Comment) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let author = match (&comment.author_name, &comment.author_host) {
        (Some(name), Some(host)) => format!("{name} @{host}"),
        (Some(name), None) => name.clone(),
        (None, _) => String::new(),
    };
    view! {
        <li class=indent_class(comment.depth) data-depth=comment.depth>
            <article class="bg-surface rounded-lg p-4">
                <header class="flex items-center justify-between gap-2 text-sm">
                    <span class="font-medium text-content">{author}</span>
                    <time class="text-xs text-content-muted" datetime=comment.created_at.clone()>
                        {i18n.format_date(&comment.created_at)}
                    </time>
                </header>
                // body_html은 서버가 sanitize한 HTML이다(계약).
                <div class="mt-2 text-sm leading-relaxed text-content-secondary wrap-break-word" inner_html=comment.body_html></div>
                <footer class="mt-2 flex items-center gap-4 text-xs text-content-muted">
                    <span class="flex items-center gap-1">
                        <Icon path=HEART />
                        <span class="sr-only">{i18n.t("show.like")}</span>
                        {comment.likes_count}
                    </span>
                    {comment
                        .reply_url
                        .map(|url| {
                            view! {
                                // 답글 작성은 아직 기존 서버 화면이 맡으므로 전체 페이지로 이동한다.
                                <a href=url rel="external" class="text-link hover:text-link-hover">
                                    {i18n.t("show.reply")}
                                </a>
                            }
                        })}
                </footer>
            </article>
        </li>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn indents_only_replies() {
        assert_eq!(indent_class(0), "");
        assert!(indent_class(1).contains("ml-6"));
    }
}
```

- [ ] **Step 6: 좋아요·부스트와 원문 보기**

`web/src/components/like_boost_buttons.rs`:

```rust
//! 기사 상세 행동 버튼(DESIGN.md §4 Article Actions): 원문 보기(Primary)와 좋아요·부스트(Secondary).

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::{self, ApiError, Method, encode_component};
use crate::components::icon::{ARROW_PATH, ARROW_TOP_RIGHT, HEART, Icon};
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::ReactionState;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Reaction {
    Like,
    Boost,
}

impl Reaction {
    pub fn path(self, slug: &str) -> String {
        let segment = match self {
            Self::Like => "like",
            Self::Boost => "boost",
        };
        format!("/articles/{}/{segment}", encode_component(slug))
    }

    /// 켜져 있으면 지우고(DELETE), 꺼져 있으면 만든다(POST).
    pub fn method(active: bool) -> Method {
        if active { Method::Delete } else { Method::Post }
    }

    fn label_key(self) -> &'static str {
        match self {
            Self::Like => "show.like",
            Self::Boost => "show.boost",
        }
    }

    fn icon(self) -> &'static str {
        match self {
            Self::Like => HEART,
            Self::Boost => ARROW_PATH,
        }
    }
}

const PILL: &str = "inline-flex min-h-11 items-center gap-2 rounded-full px-4 py-2 text-sm font-medium transition-colors focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app";

#[component]
pub fn ReactionButton(reaction: Reaction, slug: String, active: bool, count: u32) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let active = RwSignal::new(active);
    let count = RwSignal::new(count);
    let api_base = config.api_base.clone();
    let toggle = Action::new_local(move |was_active: &bool| {
        let path = reaction.path(&slug);
        let method = Reaction::method(*was_active);
        let api_base = api_base.clone();
        async move { api::send::<ReactionState>(method, &api_base, &path).await }
    });
    let login_url = config.login_url.clone();
    Effect::new(move |_| match toggle.value().get() {
        Some(Ok(state)) => {
            active.set(state.active);
            count.set(state.count);
        }
        Some(Err(ApiError::Unauthorized)) => api::redirect_to_login(&login_url),
        _ => {}
    });

    view! {
        <button
            type="button"
            class=format!("{PILL} bg-surface-muted text-content-secondary hover:bg-surface")
            aria-pressed=move || active.get().to_string()
            disabled=move || toggle.pending().get()
            on:click=move |_| {
                toggle.dispatch(active.get_untracked());
            }
        >
            <Icon path=reaction.icon() />
            {i18n.t(reaction.label_key())}
            <span class="tabular-nums">{move || count.get()}</span>
        </button>
    }
}

#[component]
pub fn ArticleActions(
    slug: String,
    original_url: Option<String>,
    liked: bool,
    likes_count: u32,
    boosted: bool,
    boosts_count: u32,
) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    view! {
        <div class="flex flex-wrap items-center gap-2">
            {original_url
                .map(|url| {
                    view! {
                        <a
                            href=url
                            target="_blank"
                            rel="external noopener"
                            class=format!("{PILL} bg-brand-solid text-brand-foreground hover:bg-brand-solid-hover")
                        >
                            {i18n.t("show.read_original")}
                            <Icon path=ARROW_TOP_RIGHT />
                        </a>
                    }
                })}
            <ReactionButton reaction=Reaction::Like slug=slug.clone() active=liked count=likes_count />
            <ReactionButton reaction=Reaction::Boost slug active=boosted count=boosts_count />
        </div>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_reaction_paths() {
        assert_eq!(Reaction::Like.path("a-b"), "/articles/a-b/like");
        assert_eq!(Reaction::Boost.path("a-b"), "/articles/a-b/boost");
    }

    #[test]
    fn toggles_between_create_and_delete() {
        assert_eq!(Reaction::method(false), Method::Post);
        assert_eq!(Reaction::method(true), Method::Delete);
    }
}
```

- [ ] **Step 7: 더 보기**

`web/src/components/load_more.rs`:

```rust
//! 목록 "더 보기". 이전 응답의 `pagination.next_page`가 있을 때만 보인다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::i18n::I18n;

#[component]
pub fn LoadMore(
    #[prop(into)] next_page: Signal<Option<String>>,
    #[prop(into)] pending: Signal<bool>,
    on_load: Callback<String>,
) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let label = i18n.t("load_more");
    view! {
        <Show when=move || next_page.with(Option::is_some)>
            <div class="mt-6 flex justify-center">
                <button
                    type="button"
                    class="min-h-11 rounded-md bg-surface-muted px-4 py-2 text-sm font-medium text-content-secondary transition-colors hover:bg-surface focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-app"
                    disabled=move || pending.get()
                    on:click=move |_| {
                        if let Some(cursor) = next_page.get_untracked() {
                            on_load.run(cursor);
                        }
                    }
                >
                    {label.clone()}
                </button>
            </div>
        </Show>
    }
}
```

- [ ] **Step 8: 모듈 선언**

`web/src/components/mod.rs`(Task 7에서 `site_header`를 더한다):

```rust
pub mod article_card;
pub mod comment_tree;
pub mod icon;
pub mod like_boost_buttons;
pub mod load_more;
```

`web/src/lib.rs`에 `pub mod components;`를 추가한다.

- [ ] **Step 9: 통과 확인**

Run:
```bash
cd web
cargo test
wasm-pack test --headless --chrome --test web
```
Expected: `cargo test`에 `comment_tree` 1개·`like_boost_buttons` 2개가 더해져 모두 통과. 브라우저 테스트 3개 통과(`test result: ok. 3 passed`).

- [ ] **Step 10: Commit**

```bash
git add web/tests/web.rs web/src/components web/src/lib.rs
git commit -m "feat(web): 기사 카드·댓글·좋아요/부스트·더 보기 컴포넌트와 브라우저 테스트 추가

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: 헤더와 테마 전환

**Files:**
- Create: `web/src/components/site_header.rs`
- Modify: `web/src/components/mod.rs`

테마는 루트 요소의 `theme-dark`/`theme-light` 클래스와 `localStorage.theme`로 정한다. Rails 레이아웃의 사전 페인트 스크립트(`app/components/layout.rb`의 `render_theme_init_script`)와 같은 규칙이다. 아직 SPA가 대체하지 않은 홈(`/`)으로 가는 링크는 `rel="external"`로 전체 페이지를 이동한다(leptos_router는 이 링크를 가로채지 않는다).

- [ ] **Step 1: 구현**

`web/src/components/site_header.rs`:

```rust
//! 상단 내비게이션과 테마 전환(DESIGN.md §4 Navigation, §11 Theme Switching).

use std::sync::Arc;

use leptos::prelude::*;

use crate::components::icon::{Icon, MOON, SUN};
use crate::config::Config;
use crate::i18n::I18n;

const NAV_LINK: &str = "rounded-md px-3 py-2 text-sm font-medium text-content-secondary hover:bg-surface-muted hover:text-content focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand";

fn root_class_list() -> Option<web_sys::DomTokenList> {
    web_sys::window()
        .and_then(|w| w.document())
        .and_then(|d| d.document_element())
        .map(|e| e.class_list())
}

/// 셸의 사전 페인트 스크립트와 같은 규칙으로 루트 클래스를 바꾸고 `localStorage.theme`에 저장한다.
fn set_theme(dark: bool) {
    if let Some(classes) = root_class_list() {
        for (name, on) in [
            ("theme-dark", dark),
            ("dark", dark),
            ("theme-light", !dark),
            ("light", !dark),
        ] {
            let _ = classes.toggle_with_force(name, on);
        }
    }
    if let Some(storage) = web_sys::window().and_then(|w| w.local_storage().ok().flatten()) {
        let _ = storage.set_item("theme", if dark { "dark" } else { "light" });
    }
}

#[component]
fn ThemeToggle() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let dark = RwSignal::new(root_class_list().is_some_and(|c| c.contains("theme-dark")));
    let to_dark = i18n.t("theme.to_dark");
    let to_light = i18n.t("theme.to_light");
    view! {
        <button
            type="button"
            class="inline-flex size-11 items-center justify-center rounded-md text-content-secondary hover:bg-surface-muted focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand"
            aria-label=move || if dark.get() { to_light.clone() } else { to_dark.clone() }
            on:click=move |_| {
                let next = !dark.get_untracked();
                set_theme(next);
                dark.set(next);
            }
        >
            {move || if dark.get() { view! { <Icon path=SUN class="size-5" /> } } else { view! { <Icon path=MOON class="size-5" /> } }}
        </button>
    }
}

#[component]
pub fn SiteHeader() -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let brand = match config.logo_url.clone() {
        Some(src) => view! { <img src=src alt=config.service_name.clone() class="h-7 w-auto" /> }.into_any(),
        None => view! { <span class="text-lg font-bold text-content">{config.service_name.clone()}</span> }.into_any(),
    };
    view! {
        <header class="bg-surface border-b border-border-strong border-t-4 border-t-brand">
            <nav aria-label=i18n.t("nav.aria_label") class="mx-auto flex max-w-5xl items-center gap-2 px-4 py-2">
                // 홈은 아직 SPA가 대체하지 않은 서버 화면이다.
                <a href="/" rel="external" class="mr-2 flex items-center">{brand}</a>
                <a href="/" rel="external" class=NAV_LINK>{i18n.t("nav.home")}</a>
                <a href="/articles" class=NAV_LINK>{i18n.t("nav.past_articles")}</a>
                <a href="/others" class=NAV_LINK>{i18n.t("nav.other_news")}</a>
                <div class="ml-auto">
                    <ThemeToggle />
                </div>
            </nav>
        </header>
    }
}
```

`web/src/components/mod.rs`에 `pub mod site_header;`를 추가한다.

- [ ] **Step 2: 확인**

Run: `cd web && cargo clippy --all-targets -- -D warnings && cargo check --target wasm32-unknown-unknown`
Expected: 경고 없음, `Finished`

- [ ] **Step 3: Commit**

```bash
git add web/src/components/site_header.rs web/src/components/mod.rs
git commit -m "feat(web): 상단 내비게이션과 테마 전환 추가

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 8: 페이지

**Files:**
- Create: `web/src/pages/mod.rs`, `web/src/pages/article_list.rs`, `web/src/pages/articles_index.rs`, `web/src/pages/articles_others.rs`, `web/src/pages/articles_tag.rs`, `web/src/pages/article_show.rs`, `web/src/pages/not_found.rs`
- Modify: `web/src/lib.rs`

목록 세 화면은 `ArticleList` 하나를 쓰고, 화면별 차이는 `ListSource`(API 경로)로만 둔다. 상세는 `DESIGN.md` §5 Article Detail Layout 순서를 따른다: 출처·시간 → 제목 → 행동 버튼 → AI 요약 → 본문 → 유사 기사(모바일 1열, md 이상 2열) → 댓글.

- [ ] **Step 1: 실패하는 테스트**

`web/src/pages/article_list.rs`와 `web/src/pages/article_show.rs`를 각각 아래 테스트 모듈만으로 만든다. `web/src/pages/mod.rs`에 `pub mod article_list;`와 `pub mod article_show;`를 쓰고, `web/src/lib.rs`에 `pub mod pages;`를 추가한다.

`web/src/pages/article_list.rs`:

```rust
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_list_paths_with_encoded_query() {
        assert_eq!(ListSource::Index { search: None }.path(None), "/articles");
        assert_eq!(
            ListSource::Index {
                search: Some("rails 8".into())
            }
            .path(Some("c1")),
            "/articles?search=rails%208&page=c1"
        );
        assert_eq!(
            ListSource::Index {
                search: Some(String::new())
            }
            .path(None),
            "/articles"
        );
        assert_eq!(
            ListSource::Others.path(Some("x")),
            "/articles/others?page=x"
        );
        assert_eq!(
            ListSource::Tag("루비".into()).path(None),
            "/articles/tag/%EB%A3%A8%EB%B9%84"
        );
    }
}
```

`web/src/pages/article_show.rs`:

```rust
#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn builds_article_api_paths() {
        assert_eq!(article_path("ruby-3-4", ""), "/articles/ruby-3-4");
        assert_eq!(
            article_path("ruby-3-4", "/posts"),
            "/articles/ruby-3-4/posts"
        );
    }
}
```

Run: `cd web && cargo test pages::`
Expected: 컴파일 실패 — `cannot find type ListSource`, `cannot find function article_path`

- [ ] **Step 2: 목록 공용 본체** (테스트 모듈 위)

```rust
//! 목록 화면 공용 본체(지난 글·그 밖의 뉴스·태그). 첫 페이지는 Resource, "더 보기"는 Action으로 읽는다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::{self, encode_component};
use crate::components::article_card::ArticleCard;
use crate::components::load_more::LoadMore;
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::{Article, ArticlesPage};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ListSource {
    Index { search: Option<String> },
    Others,
    Tag(String),
}

impl ListSource {
    /// 계약의 목록 엔드포인트 경로. `page`는 이전 응답의 `pagination.next_page` 값이다.
    pub fn path(&self, page: Option<&str>) -> String {
        let (base, mut query) = match self {
            Self::Index { search } => (
                "/articles".to_string(),
                search
                    .iter()
                    .filter(|s| !s.is_empty())
                    .map(|s| format!("search={}", encode_component(s)))
                    .collect::<Vec<_>>(),
            ),
            Self::Others => ("/articles/others".to_string(), Vec::new()),
            Self::Tag(keyword) => (
                format!("/articles/tag/{}", encode_component(keyword)),
                Vec::new(),
            ),
        };
        if let Some(page) = page {
            query.push(format!("page={}", encode_component(page)));
        }
        if query.is_empty() {
            base
        } else {
            format!("{base}?{}", query.join("&"))
        }
    }
}

#[component]
pub fn ArticleList(
    #[prop(into)] source: Signal<ListSource>,
    #[prop(into)] heading: Signal<String>,
) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let api_base = config.api_base.clone();

    let first = LocalResource::new({
        let api_base = api_base.clone();
        move || {
            let path = source.get().path(None);
            let api_base = api_base.clone();
            async move { api::get::<ArticlesPage>(&api_base, &path).await }
        }
    });
    let extra = RwSignal::new(Vec::<Article>::new());
    let next_page = RwSignal::new(None::<String>);
    Effect::new(move |_| {
        if let Some(Ok(page)) = first.get() {
            extra.set(Vec::new());
            next_page.set(page.pagination.next_page);
        }
    });

    let more = Action::new_local(move |cursor: &String| {
        let path = source.get_untracked().path(Some(cursor));
        let api_base = api_base.clone();
        async move { api::get::<ArticlesPage>(&api_base, &path).await }
    });
    Effect::new(move |_| {
        if let Some(Ok(page)) = more.value().get() {
            extra.update(|articles| articles.extend(page.articles));
            next_page.set(page.pagination.next_page);
        }
    });

    let loading = i18n.t("loading");
    let failed = i18n.t("error.generic");
    let empty = i18n.t("articles.empty");

    view! {
        <section aria-labelledby="list-heading">
            <h1 id="list-heading" class="text-3xl md:text-4xl font-bold text-content">{heading}</h1>
            <Transition fallback=move || view! { <p class="mt-6 text-sm text-content-muted">{loading.clone()}</p> }>
                {move || {
                    first
                        .get()
                        .map(|result| match result {
                            Err(_) => view! { <p role="alert" class="mt-6 text-sm text-danger-text">{failed.clone()}</p> }.into_any(),
                            Ok(page) if page.articles.is_empty() => view! { <p class="mt-6 text-sm text-content-muted">{empty.clone()}</p> }.into_any(),
                            Ok(page) => view! {
                                <ul class="mt-6 grid gap-3 md:gap-4">
                                    {page.articles.into_iter().map(|article| view! { <li><ArticleCard article /></li> }).collect_view()}
                                    <For each=move || extra.get() key=|article| article.slug.clone() let:article>
                                        <li><ArticleCard article /></li>
                                    </For>
                                </ul>
                            }.into_any(),
                        })
                }}
            </Transition>
            <LoadMore next_page pending=more.pending() on_load=Callback::new(move |cursor| { more.dispatch(cursor); }) />
        </section>
    }
}
```

- [ ] **Step 3: 목록 화면 3종**

`web/src/pages/articles_index.rs`:

```rust
use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_query_map;

use crate::i18n::I18n;
use crate::pages::article_list::{ArticleList, ListSource};

#[component]
pub fn ArticlesIndex() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let query = use_query_map();
    let source = Signal::derive(move || ListSource::Index {
        search: query.read().get("search"),
    });
    let heading = i18n.t("articles.index.heading");
    view! { <ArticleList source heading=Signal::stored(heading) /> }
}
```

`web/src/pages/articles_others.rs`:

```rust
use std::sync::Arc;

use leptos::prelude::*;

use crate::i18n::I18n;
use crate::pages::article_list::{ArticleList, ListSource};

#[component]
pub fn ArticlesOthers() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let heading = i18n.t("articles.others.heading");
    view! { <ArticleList source=Signal::stored(ListSource::Others) heading=Signal::stored(heading) /> }
}
```

`web/src/pages/articles_tag.rs`:

```rust
use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_params_map;

use crate::i18n::I18n;
use crate::pages::article_list::{ArticleList, ListSource};

#[component]
pub fn ArticlesTag() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let params = use_params_map();
    let keyword = Memo::new(move |_| params.read().get("keyword").unwrap_or_default());
    let source = Signal::derive(move || ListSource::Tag(keyword.get()));
    let heading =
        Signal::derive(move || i18n.t_with("articles.tagged.heading", &[("tag", &keyword.get())]));
    view! { <ArticleList source heading /> }
}
```

- [ ] **Step 4: 404**

`web/src/pages/not_found.rs`:

```rust
use std::sync::Arc;

use leptos::prelude::*;

use crate::i18n::I18n;

#[component]
pub fn NotFound() -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    view! { <p role="alert" class="text-sm text-content-secondary">{i18n.t("error.not_found")}</p> }
}
```

- [ ] **Step 5: 상세** (`article_show.rs`의 테스트 모듈 위)

```rust
//! 기사 상세(DESIGN.md §5 Article Detail Layout):
//! 출처·시간 → 제목 → 행동 버튼 → AI 요약 → 유사 기사 → 댓글. 단일 칼럼, 사이드바 없음.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::hooks::use_params_map;

use crate::api::{self, ApiError, encode_component};
use crate::components::article_card::ArticleCard;
use crate::components::comment_tree::CommentList;
use crate::components::like_boost_buttons::ArticleActions;
use crate::config::Config;
use crate::i18n::I18n;
use crate::pages::not_found::NotFound;
use crate::types::{ArticleDetail, ArticleEnvelope, Comments, SimilarArticles};

pub fn article_path(slug: &str, suffix: &str) -> String {
    format!("/articles/{}{suffix}", encode_component(slug))
}

#[component]
pub fn ArticleShow() -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let params = use_params_map();
    let slug = Memo::new(move |_| params.read().get("slug").unwrap_or_default());
    let api_base = config.api_base.clone();
    let detail = LocalResource::new(move || {
        let path = article_path(&slug.get(), "");
        let api_base = api_base.clone();
        async move { api::get::<ArticleEnvelope>(&api_base, &path).await }
    });
    let loading = i18n.t("loading");
    let failed = i18n.t("error.generic");

    view! {
        <Transition fallback=move || view! { <p class="text-sm text-content-muted">{loading.clone()}</p> }>
            {move || {
                detail
                    .get()
                    .map(|result| match result {
                        Ok(envelope) => view! { <ArticleView article=envelope.article /> }.into_any(),
                        Err(ApiError::NotFound) => view! { <NotFound /> }.into_any(),
                        Err(_) => view! { <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p> }.into_any(),
                    })
            }}
        </Transition>
    }
}

#[component]
fn ArticleView(article: ArticleDetail) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let base = article.base;
    let date = base.date().to_string();
    let summary = base.summary_key.clone().unwrap_or_default();
    let slug = base.slug.clone();
    let ai_summary = i18n.t("show.ai_summary");
    let intro_heading = i18n.t("show.intro_heading");
    let conclusion_heading = i18n.t("show.conclusion_heading");

    view! {
        <article class="mx-auto max-w-2xl">
            <p class="text-sm font-medium text-content-muted">
                {base.host.clone().unwrap_or_default()}
                " · "
                <time datetime=date.clone()>{i18n.format_date(&date)}</time>
            </p>
            <h1 class="mt-2 text-3xl md:text-4xl font-bold leading-tight text-content">{article.display_title}</h1>
            <div class="mt-4">
                <ArticleActions
                    slug=slug.clone()
                    original_url=base.url.clone()
                    liked=base.liked
                    likes_count=base.likers_count
                    boosted=base.boosted
                    boosts_count=base.boosts_count
                />
            </div>
            <Show when={
                let empty = summary.is_empty();
                move || !empty
            }>
                <section class="mt-6 bg-surface-elevated border-l-4 border-brand rounded-lg p-4" aria-labelledby="ai-summary">
                    <h2 id="ai-summary" class="text-xs font-bold text-accent-text">{ai_summary.clone()}</h2>
                    <ul class="mt-2 list-disc space-y-1 pl-5 text-sm leading-relaxed text-content-secondary">
                        {summary.clone().into_iter().map(|item| view! { <li>{item}</li> }).collect_view()}
                    </ul>
                </section>
            </Show>
            <div class="mt-6 prose dark:prose-invert max-w-none prose-headings:text-prose-heading-accent prose-strong:text-prose-strong-accent">
                {article.introduction.map(|text| view! {
                    <h2>{intro_heading}</h2>
                    <p>{text}</p>
                })}
                // body_html은 서버가 sanitize한 HTML이다(계약). id는 JSON-LD speakable 선택자다.
                {article.body_html.map(|html| view! { <div id="article-detail-body" inner_html=html></div> })}
                {article.conclusion.map(|text| view! {
                    <h2>{conclusion_heading}</h2>
                    <p>{text}</p>
                })}
            </div>
            <SimilarSection slug=slug.clone() />
            <CommentsSection slug />
        </article>
    }
}

#[component]
fn SimilarSection(slug: String) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let path = article_path(&slug, "/similar");
    let api_base = config.api_base.clone();
    let similar = LocalResource::new(move || {
        let (api_base, path) = (api_base.clone(), path.clone());
        async move { api::get::<SimilarArticles>(&api_base, &path).await }
    });
    let heading = i18n.t("show.similar_heading");
    view! {
        <Transition fallback=|| ()>
            {move || {
                similar
                    .get()
                    .and_then(Result::ok)
                    .filter(|found| !found.articles.is_empty())
                    .map(|found| view! {
                        <section class="mt-10" aria-labelledby="similar-heading">
                            <h2 id="similar-heading" class="text-lg font-semibold text-content">{heading.clone()}</h2>
                            <ul class="mt-3 grid gap-3 md:grid-cols-2 md:gap-4">
                                {found.articles.into_iter().map(|article| view! { <li><ArticleCard article /></li> }).collect_view()}
                            </ul>
                        </section>
                    })
            }}
        </Transition>
    }
}

#[component]
fn CommentsSection(slug: String) -> impl IntoView {
    let config = expect_context::<Arc<Config>>();
    let i18n = expect_context::<Arc<I18n>>();
    let path = article_path(&slug, "/posts");
    let api_base = config.api_base.clone();
    let comments = LocalResource::new(move || {
        let (api_base, path) = (api_base.clone(), path.clone());
        async move { api::get::<Comments>(&api_base, &path).await }
    });
    let failed = i18n.t("error.generic");
    view! {
        <section id="comments" class="mt-10" aria-labelledby="comments-heading">
            <h2 id="comments-heading" class="text-lg font-semibold text-content">{i18n.t("show.comments_heading")}</h2>
            <div class="mt-3">
                <Transition fallback=|| ()>
                    {move || {
                        comments
                            .get()
                            .map(|result| match result {
                                Ok(found) => view! { <CommentList comments=found.posts /> }.into_any(),
                                Err(_) => view! { <p role="alert" class="text-sm text-danger-text">{failed.clone()}</p> }.into_any(),
                            })
                    }}
                </Transition>
            </div>
        </section>
    }
}
```

- [ ] **Step 6: 모듈 선언**

`web/src/pages/mod.rs`:

```rust
pub mod article_list;
pub mod article_show;
pub mod articles_index;
pub mod articles_others;
pub mod articles_tag;
pub mod not_found;
```

- [ ] **Step 7: 통과 확인**

Run: `cd web && cargo test pages:: && cargo check --target wasm32-unknown-unknown`
Expected: 2개 통과, `Finished`

- [ ] **Step 8: Commit**

```bash
git add web/src/pages web/src/lib.rs
git commit -m "feat(web): 기사 목록 3종(공용 본체)·상세·404 페이지 추가

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 9: 앱 셸, 빌드 설정, 스타일

**Files:**
- Create: `web/src/app.rs`, `web/index.html`, `web/Trunk.toml`, `web/config.json`, `web/style/tokens.css`, `web/style/app.css`
- Modify: `web/src/main.rs`, `web/src/lib.rs`

- [ ] **Step 1: 앱**

`web/src/app.rs`:

```rust
//! 앱 진입점: config.json → i18n → 라우터.

use std::sync::Arc;

use leptos::prelude::*;
use leptos_router::components::{Route, Router, Routes};
use leptos_router::path;

use crate::components::site_header::SiteHeader;
use crate::config::Config;
use crate::i18n::{I18n, Locale};
use crate::meta::MetaSync;
use crate::pages::article_show::ArticleShow;
use crate::pages::articles_index::ArticlesIndex;
use crate::pages::articles_others::ArticlesOthers;
use crate::pages::articles_tag::ArticlesTag;
use crate::pages::not_found::NotFound;

pub fn start() {
    leptos::mount::mount_to_body(App);
}

/// 서비스 브랜드 토큰 override(`config.tokens_css`)를 기본 토큰 뒤에 붙인다.
fn install_tokens_css(href: &str) {
    let Some(document) = web_sys::window().and_then(|w| w.document()) else {
        return;
    };
    let (Ok(link), Some(head)) = (document.create_element("link"), document.head()) else {
        return;
    };
    let _ = link.set_attribute("rel", "stylesheet");
    let _ = link.set_attribute("href", href);
    let _ = head.append_child(&link);
}

#[component]
pub fn App() -> impl IntoView {
    provide_context(Arc::new(I18n::new(Locale::from_document())));
    let config = LocalResource::new(Config::load);
    view! {
        <Suspense fallback=|| ()>
            {move || {
                config
                    .get()
                    .map(|result| match result {
                        Ok(config) => view! { <Shell config=Arc::new(config) /> }.into_any(),
                        Err(message) => view! { <p role="alert" class="p-4 text-sm text-danger-text">{message}</p> }.into_any(),
                    })
            }}
        </Suspense>
    }
}

#[component]
fn Shell(config: Arc<Config>) -> impl IntoView {
    if let Some(href) = &config.tokens_css {
        install_tokens_css(href);
    }
    provide_context(config);
    let i18n = expect_context::<Arc<I18n>>();
    view! {
        <Router>
            <a
                href="#main"
                rel="external"
                class="sr-only focus:not-sr-only focus:absolute focus:left-4 focus:top-4 focus:z-50 focus:rounded-md focus:bg-surface focus:px-4 focus:py-2 focus:text-content"
            >
                {i18n.t("skip_to_content")}
            </a>
            <SiteHeader />
            <MetaSync />
            <main id="main" class="mx-auto max-w-5xl px-4 py-6 md:py-8">
                <Routes fallback=NotFound>
                    <Route path=path!("/articles") view=ArticlesIndex />
                    <Route path=path!("/others") view=ArticlesOthers />
                    <Route path=path!("/tag/:keyword") view=ArticlesTag />
                    <Route path=path!("/articles/:slug") view=ArticleShow />
                </Routes>
            </main>
        </Router>
    }
}
```

`web/src/main.rs`를 바꾼다.

```rust
fn main() {
    news_spa::app::start();
}
```

최종 `web/src/lib.rs`:

```rust
pub mod api;
pub mod app;
pub mod components;
pub mod config;
pub mod i18n;
pub mod meta;
pub mod pages;
pub mod types;
```

- [ ] **Step 2: 셸 템플릿**

`web/index.html`. `<!--HEAD-->`는 1단계-C의 셸 서빙 쪽이 meta 계약을 렌더링해 넣는 자리다. 테마 사전 페인트 스크립트는 Rails 레이아웃과 같은 규칙이다.

```html
<!doctype html>
<html lang="ko">
  <head>
    <meta charset="utf-8" />
    <meta name="viewport" content="width=device-width, initial-scale=1" />
    <meta name="description" content="" />
    <!--HEAD-->
    <script>
      // 셸 서빙 쪽(Rails 레이아웃)과 같은 규칙: localStorage.theme > prefers-color-scheme. 페인트 전에 루트 클래스를 정한다.
      (function () {
        var d = document.documentElement;
        var stored;
        try { stored = localStorage.theme; } catch (e) { stored = null; }
        var dark = stored === "dark" || (stored !== "light" && window.matchMedia("(prefers-color-scheme: dark)").matches);
        d.classList.toggle("dark", dark);
        d.classList.toggle("light", !dark);
        d.classList.toggle("theme-dark", dark);
        d.classList.toggle("theme-light", !dark);
      })();
    </script>
    <link rel="preconnect" href="https://fonts.googleapis.com" />
    <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
    <link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Noto+Sans+KR:wght@400;500;700&display=swap" />
    <link data-trunk rel="tailwind-css" href="style/app.css" />
    <link data-trunk rel="copy-file" href="config.json" />
    <link data-trunk rel="rust" data-bin="news-spa" data-wasm-opt="z" />
  </head>
  <body></body>
</html>
```

- [ ] **Step 3: Trunk와 개발용 설정**

`web/Trunk.toml`:

```toml
[build]
target = "index.html"
dist = "dist"
public_url = "/spa-assets/"

[tools]
# Rails 쪽 tailwindcss-ruby와 같은 메이저·마이너를 쓴다.
tailwindcss = "4.3.4"

# 개발 서버: API는 로컬 Rails로 보낸다. 쿠키는 포트와 무관하게 localhost에 붙으므로 Rails에서 로그인한 세션이 그대로 쓰인다.
[[proxy]]
rewrite = "/api/v1/"
backend = "http://localhost:3000/api/v1/"

# 개발 서버는 `trunk serve --public-url /`로 루트에서 띄운다(SPA 경로 fallback). 앱이 읽는 /spa-assets/config.json은 같은 서버의 /config.json으로 넘긴다.
[[proxy]]
rewrite = "/spa-assets/"
backend = "http://localhost:8080/"
```

`web/config.json`(개발 서버용. 배포 설정은 1단계-C의 `config/spa/config.json`이 덮어쓴다):

```json
{
  "service_name": "Ruby-News",
  "logo_url": null,
  "login_url": "http://localhost:3000/login",
  "api_base": "/api/v1"
}
```

- [ ] **Step 4: 스타일**

토큰은 한 번 복사한 사본을 갖는다(스펙의 shortcut: 토큰을 바꿀 때는 두 파일을 같은 PR에서 함께 고친다).

Run: `cp app/assets/tailwind/tokens.css web/style/tokens.css`

`web/style/app.css`. 유틸리티 이름은 Rails의 `app/assets/tailwind/application.css` `@theme inline`과 같게 맞춘다(SPA가 쓰는 것만 옮긴다).

```css
@import "tailwindcss";
@import "./tokens.css";

@plugin "@tailwindcss/typography";

@source "../src";

@custom-variant dark (&:is(.theme-dark *, .dark *));

:root {
    --radius: 0.625rem;
}

/* 시맨틱 토큰 → Tailwind 유틸리티 이름. Rails의 app/assets/tailwind/application.css와 같은 이름을 쓴다(DESIGN.md §11). */
@theme inline {
    --radius-sm: calc(var(--radius) - 4px);
    --radius-md: calc(var(--radius) - 2px);
    --radius-lg: var(--radius);
    --radius-xl: calc(var(--radius) + 4px);
    --radius-2xl: calc(var(--radius) + 14px);

    --color-app: var(--color-bg-primary);
    --color-surface: var(--color-bg-secondary);
    --color-surface-muted: var(--color-bg-tertiary);
    --color-surface-hover: var(--color-bg-hover);
    --color-surface-elevated: var(--color-bg-elevated);
    --color-content: var(--color-text-primary);
    --color-content-secondary: var(--color-text-secondary);
    --color-content-muted: var(--color-text-muted);
    --color-content-disabled: var(--color-text-disabled);
    --color-border-strong: var(--semantic-border);
    --color-border-muted: var(--color-border-light);
    --color-border-subtle: var(--color-border-dark);
    --color-brand: var(--semantic-brand);
    --color-brand-solid: var(--semantic-brand-solid);
    --color-brand-solid-hover: var(--semantic-brand-solid-hover);
    --color-brand-foreground: oklch(1 0 0);
    --color-link: var(--semantic-link);
    --color-link-hover: var(--semantic-link-hover);
    --color-accent-text: var(--semantic-accent-text);
    --color-danger-text: var(--semantic-danger-text);
    --color-prose-heading-accent: var(--color-accent-text);
    --color-prose-strong-accent: var(--color-prose-strong);
}

@layer base {
    body {
        @apply bg-app text-content antialiased;
        font-family: var(--app-font-sans);
    }

    @media (prefers-reduced-motion: reduce) {
        *,
        *::before,
        *::after {
            transition-duration: 0.01ms !important;
            animation-duration: 0.01ms !important;
        }
    }
}
```

- [ ] **Step 5: release 빌드**

Run:
```bash
cd web
trunk build --release
grep -c '<!--HEAD-->' dist/index.html
grep -o '/spa-assets/[a-z0-9_-]*\.\(css\|js\|wasm\)' dist/index.html
grep -cF 'bg-surface-elevated' dist/*.css
```
Expected: 빌드 성공(처음에는 Tailwind CLI·wasm-bindgen·wasm-opt를 내려받는다), `<!--HEAD-->` 1개, 자산 경로가 모두 `/spa-assets/`로 시작, 토큰 유틸리티가 CSS에 있음. wasm은 약 550KB다.

- [ ] **Step 6: fixture 스텁으로 화면 확인**

로컬 Rails 대신 계약 fixture를 돌려주는 임시 스텁을 띄운다. 스텁은 커밋하지 않는다.

`/tmp/spa_stub_api.py`:

```python
import os, sys
from http.server import BaseHTTPRequestHandler, HTTPServer

CONTRACT = sys.argv[1]
ROUTES = [
    ("/api/v1/articles/ruby-3-4-features/similar", "article_similar"),
    ("/api/v1/articles/ruby-3-4-features/posts", "article_posts"),
    ("/api/v1/articles/ruby-3-4-features", "article_show"),
    ("/api/v1/meta", "meta_article"),
    ("/api/v1/articles", "articles_index"),
]

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        path = self.path.split("?")[0]
        for prefix, name in ROUTES:
            if path == prefix:
                body = open(os.path.join(CONTRACT, name + ".json"), "rb").read()
                self.send_response(200)
                break
        else:
            body = b'{"error":"not_found"}'
            self.send_response(404)
        self.send_header("Content-Type", "application/json")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass

HTTPServer(("127.0.0.1", 3000), Handler).serve_forever()
```

Run(두 터미널):
```bash
python3 -I /tmp/spa_stub_api.py web/contract
cd web && trunk serve --port 8080 --public-url /
```

브라우저에서 확인한다(fixture slug가 다르면 주소와 스텁 `ROUTES`의 slug를 그 값으로 바꾼다).
- `http://localhost:8080/articles`: 제목 "지난 글들", 카드 3개(출처·날짜 → 제목 → 요약 → 반응 수)
- `http://localhost:8080/articles/ruby-3-4-features`: 출처·날짜 → 제목 → 원문 보기·좋아요·부스트 → AI 요약 → 도입·본문·결론 → 관련 글들 → 댓글 2개(답글은 들여쓰기, "답글" 링크는 루트에만)
- 헤더의 테마 버튼으로 다크/라이트가 바뀌고, 새로고침해도 유지된다
- 카드 제목을 누르면 전체 새로고침 없이 상세로 이동하고 탭 제목이 바뀐다

확인 후 두 프로세스를 끈다.

- [ ] **Step 7: 전체 검사**

Run:
```bash
cd web
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo clippy --target wasm32-unknown-unknown --all-targets -- -D warnings
cargo test
wasm-pack test --headless --chrome --test web
```
Expected: 모두 통과. `cargo test`는 단위 17개 + 계약 6개.

- [ ] **Step 8: Commit**

```bash
git add web/src/app.rs web/src/main.rs web/src/lib.rs web/index.html web/Trunk.toml web/config.json web/style
git commit -m "feat(web): 앱 셸·라우터와 Trunk·Tailwind v4 빌드 설정 추가

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 10: CI `web` job

**Files:**
- Modify: `.github/workflows/ci.yml`

- [ ] **Step 1: job 추가**

`.github/workflows/ci.yml`의 `jobs:` 아래, `scan_ruby:` job 앞에 추가한다. 툴체인은 `web/rust-toolchain.toml`을 따른다.

```yaml
  web:
    runs-on: ubuntu-latest
    defaults:
      run:
        working-directory: web
    steps:
      - name: Checkout code
        uses: actions/checkout@v7

      - name: Set up Rust
        uses: actions-rust-lang/setup-rust-toolchain@v1
        with:
          toolchain: 1.100.1
          target: wasm32-unknown-unknown
          components: clippy, rustfmt
          rustflags: ""
          cache-workspaces: web

      - name: Install trunk and wasm-pack
        uses: taiki-e/install-action@v2
        with:
          tool: trunk@0.22.2,wasm-pack@0.15.1

      - name: Format
        run: cargo fmt --check

      - name: Clippy
        run: |
          cargo clippy --all-targets -- -D warnings
          cargo clippy --target wasm32-unknown-unknown --all-targets -- -D warnings

      - name: Unit and contract tests
        run: cargo test

      - name: Component tests (headless Chrome)
        run: wasm-pack test --headless --chrome --test web

      - name: Release build
        run: trunk build --release
```

툴체인 값은 `web/rust-toolchain.toml`과 같게 적는다(두 곳을 함께 고친다). `web/`에서 실행하는 cargo는 어차피 `rust-toolchain.toml`을 따르므로 버전이 어긋나면 rustup이 그 버전을 추가로 내려받는다. `rustflags: ""`는 이 액션의 기본값 `-D warnings`가 의존성 빌드까지 실패시키지 않도록 끈다(경고는 clippy 단계가 `-D warnings`로 막는다).

- [ ] **Step 2: 로컬에서 같은 명령 확인**

Task 9 Step 7과 `trunk build --release`를 다시 실행한다.
Expected: 모두 통과

- [ ] **Step 3: Commit**

```bash
git add .github/workflows/ci.yml
git commit -m "ci: SPA web job 추가 (fmt·clippy·cargo test·브라우저 테스트·trunk build)

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

PR을 올린 뒤 `web` job이 실제로 통과하는지 확인한다. 이 job은 로컬에서 그대로 재현할 수 없으므로(GitHub 러너의 Chrome·chromedriver) 실패하면 로그의 첫 오류부터 고친다.

---

### Task 11: 문서

**Files:**
- Create: `web/README.md`
- Modify: `AGENTS.md`, `docs/rubypowers/specs/2026-12-01-rails-api-spa-split-design.md`

- [ ] **Step 1: web/README.md**

````markdown
# web — SPA 프런트엔드 (Leptos CSR)

이 디렉터리는 독립 프로젝트다. `web/` 밖의 파일을 참조하지 않는다. 백엔드와는 HTTP 계약(`/api/v1`, meta 계약, 같은 출처 세션 쿠키)으로만 연결된다.

## 준비

```bash
rustup target add wasm32-unknown-unknown
brew install trunk wasm-pack
```

## 개발 서버

```bash
trunk serve --port 8080 --public-url /
```

- `/api/v1/*`은 `http://localhost:3000`(Rails)으로 프록시한다(`Trunk.toml`).
- 개발 서버는 루트(`/`)에서 띄운다. release 빌드의 자산 경로는 `/spa-assets/`다.
- 로그인이 필요한 동작(좋아요·부스트)은 Rails(`http://localhost:3000/login`)에서 로그인하면 같은 `localhost` 쿠키로 동작한다.

## 검증

```bash
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo test                                      # 단위·계약 테스트
wasm-pack test --headless --chrome --test web   # 컴포넌트 브라우저 테스트
trunk build --release                           # dist/
```

## 계약 fixture

`contract/*.json`은 백엔드의 실제 응답이다. API 응답 모양이 바뀌면 백엔드 저장소에서 다시 만든다.

```bash
SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb
```

## 규칙

- UI 문구는 `locales/{ko,ja}.json`에 추가한다. 두 파일의 키는 같아야 한다(`cargo test`가 검사).
- 색은 시맨틱 토큰 클래스만 쓴다. `style/tokens.css`는 Rails `app/assets/tailwind/tokens.css`의 사본이다. 토큰을 바꿀 때 두 파일을 같은 PR에서 고친다.
- 인라인 style을 쓰지 않는다. 다크 모드는 루트 `theme-dark` 클래스(`dark:` variant)로 처리한다.
````

- [ ] **Step 2: AGENTS.md**

`## Phlex 컴포넌트·스타일링 규칙` 절 바로 앞에 새 절을 추가한다(스펙 "롤백과 정리"·"UI 문구 소유권").

```markdown
## SPA(`web/`) 규칙

- SPA로 대체하는 경로(`/articles`, `/others`, `/tag/:keyword`, `/articles/:slug`)의 화면은 `web/`(Leptos)에서 작성한다.
- `web/`은 바깥 파일을 참조하지 않는다. 백엔드와는 `swagger/v1/swagger.yaml`, meta 계약, 같은 출처 세션 쿠키로만 연결된다.
- SPA 문구는 `web/locales/{ko,ja}.json`에 추가한다(새 번역 키는 `config/locales/ko.yml`에 둔다는 규칙의 예외).
- 디자인 토큰·접근성 규칙(`DESIGN.md`)은 SPA에도 똑같이 적용한다.
- API 응답 모양을 바꾸면 같은 PR에서 `SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb`로 `web/contract/`를 다시 만든다.
```

- [ ] **Step 3: 스펙의 어긋난 서술 정정**

`docs/rubypowers/specs/2026-12-01-rails-api-spa-split-design.md`에서 1단계-A 구현(#1206)과 다른 네 곳을 고친다.

1. API 확장 표의 `GET /articles/:slug/posts` 행 내용을 바꾼다.
   - 전: `댓글 목록. nested set 순서와 depth를 포함하고 \`PostSerializer\`를 재사용한다. kept만 포함`
   - 후: `댓글 목록. 화면 표시 순서(루트 최신순, 답글 오래된순, 같은 시각은 id순)와 depth를 포함하고 \`PostSerializer\`를 재사용한다. kept만 포함하고 HTML과 같이 \`CommentThread::MAX_DEPTH\`(1)까지만 내보낸다`
2. "meta 생성" 절의 첫 항목을 바꾼다.
   - 전: `` `Api::V1::MetaController`와 `SpaController`는 같은 함수 모듈(`app/functions/spa_meta.rb`)을 쓴다. ``
   - 후: `` `Api::V1::MetaController`와 `SpaController`는 같은 컨트롤러 concern(`app/controllers/concerns/spa_meta.rb`)을 쓴다(1단계-A 계획의 "스펙과 다르게 정한 점" 1). ``
   - 같은 절의 "이 함수 모듈로 옮기고"·"이 모듈을 쓰게"를 "이 concern으로 옮기고"·"이 concern을 쓰게"로 바꾼다.
3. "댓글 작성 경로" 절의 마지막에서 두 번째 항목을 바꾼다.
   - 전: `` `Post`의 `awesome_nested_set` 트리 구조와 답글 동작은 그대로 유지한다. 이 단계에서 새로운 댓글 깊이 상한을 도입하지 않는다. ``
   - 후: `` `Post`의 `awesome_nested_set` 트리 구조와 답글 동작은 그대로 유지한다. 표시 깊이는 기존 HTML 규칙(루트에만 답글)을 `CommentThread::MAX_DEPTH`로 옮겨 API도 따른다. 서버 쪽 저장 깊이 제한은 도입하지 않는다. ``
4. "테스트 > Rails" 목록의 두 항목을 바꾼다.
   - 전: `` `SpaMeta` 함수 모듈: 기사 상세의 title, ... 같은지 확인한다. `` → 후: 같은 문장에서 `함수 모듈`을 `concern`으로
   - 전: `세션 쿠키 쓰기는 유효한 CSRF 헤더로만 성공하고, 토큰 누락·불일치 시 403으로 거부되며, Bearer 전용 쓰기는 세션 토큰 없이 성공하는지 확인한다.`
   - 후: `세션 쿠키 쓰기는 JSON Content-Type이면 성공하고, 폼이 보낼 수 있는 Content-Type(form-urlencoded, text/plain)이나 Content-Type 없는 요청은 422로 거부되는지 확인한다(\`spec/requests/api/v1/cookie_session_spec.rb\`).`

- [ ] **Step 4: Commit**

```bash
git add web/README.md AGENTS.md docs/rubypowers/specs/2026-12-01-rails-api-spa-split-design.md
git commit -m "docs: SPA(web/) 개발 안내와 AGENTS 규칙 추가, 스펙을 1단계-A 구현에 맞춰 정정

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 12: 전체 검증과 PR

- [ ] **Step 1: SPA 검증**

Run: Task 9 Step 7의 명령 전부와 `cd web && trunk build --release`
Expected: 모두 통과

- [ ] **Step 2: Rails 쪽 회귀 확인**

Rails 코드는 테스트 파일 하나만 늘었지만 저장소 게이트를 돌린다.

Run:
```bash
bundle exec rspec
bin/rails test
bin/rake quality
bin/rubocop
```
Expected: 모두 통과. `bin/rake quality` 4개 게이트 수치를 PR 설명에 적는다. `spa_contract_fixtures_spec`은 `1 pending`으로 보인다.

- [ ] **Step 3: graphify 갱신**

Run: `graphify update .`

- [ ] **Step 4: PR**

push 전에 같은 브랜치의 PR이 이미 머지되지 않았는지 확인한다(`gh pr view --json state`). PR 설명에 다음을 적는다.
- 범위: `web/` Leptos 앱(4개 화면), 계약 fixture와 생성 spec, CI `web` job, 문서. Rails 라우트·운영 화면은 바뀌지 않는다.
- Leptos 0.9.0-rc1 선택 이유(사용자 지시)와 0.9 정식 후 버전 올림 예정
- 1단계-C로 넘긴 것: 셸 서빙·라우트 전환·`config/spa`·Docker·토큰 override 대비 검증·`return_to`·`posts/new`·`comment_url`·검색 UI 결정
- 검증 결과(각 명령 출력 요약, 품질 게이트 수치, 화면 확인 결과)
