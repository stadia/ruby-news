# Rails API 백엔드와 Leptos SPA 분리 — 1단계: 기반과 기사 목록·상세

## 배경과 목표

지금은 Rails가 화면 전체를 서버에서 렌더링한다. 화면은 Phlex 뷰·컴포넌트(약 185개 파일)와 Stimulus 컨트롤러 18개로 되어 있다. 이것을 "Rails = API 백엔드, 브라우저 = Leptos SPA" 구조로 **점진 전환**한다.

이 스펙은 첫 하위 프로젝트만 다룬다. 범위는 SPA 기반(빌드·서빙·셸 주입·i18n·CI)을 갖추고, 기사 목록·태그·others·상세 화면을 SPA로 대체하는 것이다. 나머지 화면(프로필, 블로그, 피드, 팔로우, 계정 등)은 이후 스펙에서 같은 방식으로 옮긴다.

### Rails에 계속 남는 것 (전환 대상 아님)

- fedipub/ActivityPub(`/actors`, `/activities` 등): 연합 서버가 직접 조회하는 엔드포인트
- madmin 관리자 화면, OAuth 콜백

### 이번에는 그대로 두지만 이후 전환할 것

- Devise 로그인·가입·비밀번호 화면
- `/articles/:slug.md` 마크다운 응답
- 아직 대체하지 않은 모든 Phlex 화면

## 아키텍처

```
브라우저 ──▶ Rails (같은 도메인)
              ├─ /api/v1/*                 JSON (기존 + 이번 확장)
              ├─ SPA 경로                  SpaController#show
              │   /articles, /others, /tag/:keyword, /articles/:slug
              │     → web/dist/index.html 셸 + 경로별 meta/OG/JSON-LD + i18n JSON 주입
              ├─ /spa-assets/*             Trunk 산출물(wasm/js/css), public/에서 정적 서빙
              └─ 그 밖의 경로               기존 Rails 화면(Phlex, fedipub, madmin …)
```

### 셸 주입 (`SpaController`)

- 빌드된 `public/spa-assets/index.html`을 읽는다. production에서는 프로세스당 한 번만 읽어 캐시한다. 그런 다음 `<!--META-->`와 `<!--I18N-->` 자리 표시자를 바꿔 넣는다.
- meta 생성은 지금 있는 로직을 재사용한다. 기사 상세의 `prepare_article_metadata`와 `Layout::MetaTags`·`Layout::StructuredData`의 출력 부분이 그 대상이다. 공용으로 쓰도록 꺼내되, HTML 결과는 지금과 같아야 한다.
- 기사 상세 셸은 응답 전에 `Article`을 조회한다. 없거나 discarded이면 지금처럼 404를 돌려준다. 현재 locale로 번역이 없으면 `robots noindex`를 붙이는 기존 규칙도 유지한다.
- i18n은 SPA가 쓰는 키만 골라 `<script type="application/json" id="i18n">`에 넣는다. 날짜 `:short` 포맷 문자열도 함께 넣는다. 번역 원본은 `config/locales/*.yml` 하나뿐이다.

### 인증

- 같은 도메인의 Devise 세션 쿠키를 쓴다. `Api::V1::BaseController`가 `ApplicationController`를 상속하므로 세션 인증이 이미 동작한다. JSON 요청은 CSRF 면제 대상이다(`skip_csrf_for_api_request?`). 그래서 SPA는 `credentials: "same-origin"`으로 fetch하기만 하면 된다.
- 로그인 상태는 `GET /api/v1/account`로 확인한다. 401을 받으면 `/login?return_to=<현재 경로>`로 전체 페이지를 이동한다.

## API 확장 (`/api/v1`)

| 엔드포인트 | 상태 | 내용 |
|---|---|---|
| `GET /articles`, `/articles/others`, `/articles/tag/:keyword` | 기존 | 그대로 사용 |
| `GET /articles/:slug` | 신규 | 기사 상세. `ArticleSerializer`에 상세 속성을 추가한다(요약 본문, 썸네일 URL, display title 등). liked/boosted 포함 |
| `GET /articles/:slug/similar` | 신규 | 유사 기사 최대 4건. `ArticlesController#similar_articles`를 `app/functions`의 함수 모듈로 옮겨 HTML과 API가 함께 쓴다 |
| `GET /articles/:slug/posts` | 신규 | 댓글 목록. nested set 순서(lft)와 depth를 포함하고 `PostSerializer`를 재사용한다. kept만 포함 |
| like/boost 생성·삭제 | 기존 | 그대로 사용 |

- 오류 형식은 기존 `{ "error": "<code>" }`를 따른다(not_found, parameter_missing …).
- locale은 도메인별 기존 규칙을 따르고, 번역된 필드는 응답에 그대로 담긴다.
- 날짜는 ISO8601로 내보낸다.
- `Article`의 AI 요약, embedding, `discarded_at`, `social_post_ids` 구조는 건드리지 않는다. serializer에 읽기 전용 속성만 추가한다.

## 댓글 작성 경로 (이번 범위는 읽기만)

- SPA는 댓글을 읽기만 한다.
- 대댓글 "답글" 링크는 `/posts/:slug`로 보낸다. 기존 `Views::Posts::Show`에 있는 `Posts::ReplyForm`이 처리한다.
- 최상위 "댓글 쓰기" 링크는 새 Phlex 화면 `GET /articles/:slug/posts/new`로 보낸다. 이 화면은 기존 `Components::Comments::CommentForm`만 렌더링한다. 로그인이 필요하다.
- `PostsController#create`(기사 댓글)는 HTML 요청이면 작성에 성공한 뒤 `/articles/:slug#comments`로 redirect한다. 기존 turbo_stream 응답은 유지한다.
- `awesome_nested_set` 구조와 `Comment::MAX_DEPTH` 제한은 바꾸지 않는다.

## Leptos 앱 (`web/`)

```
web/
  Cargo.toml          leptos (csr), leptos_router, gloo-net, serde, wasm-bindgen-test(dev)
  Trunk.toml          public_url = "/spa-assets/", dist = "../public/spa-assets"
  index.html          셸 템플릿 (<!--META-->, <!--I18N--> 자리 표시)
  style/app.css       @import "../../app/assets/tailwind/tokens.css" + Tailwind v4
  src/main.rs         mount + Router
  src/api.rs          fetch 래퍼: same-origin 쿠키, JSON 파싱, {error} → ApiError, 401 → 로그인 이동
  src/types.rs        Article, ArticleDetail, Post, Pagination (serde)
  src/i18n.rs         #i18n JSON 로드, t(key), 날짜 포맷
  src/pages/          articles_index.rs, articles_others.rs, articles_tag.rs, article_show.rs
  src/components/     article_card.rs, comment_tree.rs, like_boost_buttons.rs, load_more.rs
```

- 라우트: `/articles`, `/others`, `/tag/:keyword`, `/articles/:slug`(기존 HTML 경로와 동일). `/`(`home#index`)는 이번 범위 밖이다. 이 밖으로 가는 링크는 일반 `<a>`로 두어 전체 페이지를 이동한다.
- 데이터 로딩은 `Resource`, like/boost 같은 변경은 `Action`을 쓴다. 목록은 keyset `next_page`를 이용한 "더 보기" 방식이다.
- 스타일:
  - 시맨틱 토큰 클래스만 쓴다. Tailwind 색상 클래스를 직접 쓰지 않는다.
  - v4 유틸리티 명칭을 쓴다.
  - 인라인 style은 쓰지 않는다.
  - 다크 모드는 루트의 `theme-dark` 클래스로 처리한다.
  - RubyUI 컴포넌트에서 쓰던 클래스 조합과 `DESIGN.md`의 접근성 기준을 Leptos 컴포넌트에 그대로 옮긴다.
- 아이콘은 Hero 아이콘 SVG를 쓴다. PhlexIcons와 같은 원본이다.

## 테스트

AGENTS.md에 따라 테스트를 먼저 쓰고(RED→GREEN) PostgreSQL 기준으로 검증한다.

- **Rails**
  - rswag request spec: `articles#show`, `similar`, `posts` 읽기. 404, discarded, 비로그인 상태의 liked=false를 확인한다.
  - `SpaController`: 경로별 title, description, OG, JSON-LD, i18n JSON이 주입되는지 본다. 없는 slug는 404, 번역이 없으면 noindex가 붙는지 확인한다. 셸 파일은 테스트용 fixture를 쓴다.
  - `GET /articles/:slug/posts/new`: 비로그인 시 로그인으로 redirect, 로그인 시 폼 렌더링을 확인한다. 기사 댓글 HTML 작성 후 redirect도 확인한다.
  - 유사 기사 함수 모듈의 단위 테스트.
  - 대체된 경로의 기존 Phlex HTML 테스트는 SPA 셸 테스트로 옮긴다.
- **Leptos**: `cargo test`로 `api.rs`(오류 매핑, 401 처리), i18n 조회와 날짜 포맷, 댓글 depth 배치를 검사한다. 핵심 컴포넌트 두세 개는 `wasm-bindgen-test`로 확인한다.
- **수동 점검**: 배포 전에 브라우저로 목록 → 태그 → 상세 → 좋아요/부스트 → 댓글/답글 링크 흐름과 OG 미리보기(셸 소스 확인)를 점검한다.
- E2E 자동화는 이번 범위에 넣지 않는다.

## CI·배포

- **CI**
  - 새 `web` job에서 `cargo fmt --check`, `cargo clippy -- -D warnings`, `cargo test`, `trunk build --release`를 실행한다.
  - Rails 테스트는 fixture 셸을 쓰므로 `web` 산출물 없이 돈다.
  - `bin/rake quality`, packwerk, sorbet은 기존 그대로 돌린다. `SpaController`는 presentation 층이다.
- **Docker**: `rust` builder stage를 추가한다.
  - wasm32 target과 trunk를 설치하고 cargo 캐시 mount를 쓴다.
  - `trunk build --release`를 실행하고, 결과를 최종 이미지의 `public/spa-assets`로 복사한다.

## 롤백과 정리

- SPA 경로 전환은 `config/routes.rb`의 한 블록에 모은다. 되돌리려면 그 블록만 되돌리면 되고, 그러면 기존 Phlex 화면이 다시 서빙된다. feature flag는 두지 않는다.
- 대체된 `Views::Articles::Index/Others/Tagged/Show`와 그 화면에서만 쓰는 컴포넌트는 이번 PR에서 지우지 않는다. 운영에서 안정된 것을 확인한 뒤 후속 PR에서 삭제한다.
- AGENTS.md에 예외를 추가한다: "SPA로 대체된 경로의 화면은 `web/`(Leptos)에서 작성한다. 디자인 토큰·접근성 규칙은 동일하게 적용한다."

## 범위 밖 (후속 스펙)

- 나머지 화면의 SPA 전환과 Phlex 삭제
- SPA에서 댓글·블로그 작성
- 로그인·가입·비밀번호 화면의 SPA 전환
- `/articles/:slug.md` 마크다운 응답의 전환
- E2E 테스트 자동화
- iOS 앱

## Decisions

- **전환 방식: 점진 전환.** API를 화면 단위로 넓히면서 SPA가 경로를 하나씩 대체하고, 대체가 끝난 경로의 Phlex는 삭제한다. — 서비스를 멈추지 않으려고, 두 UI를 오래 병행 유지하지 않으려고.
- **SEO: Rails가 SPA 셸 HTML에 경로별 meta, OG, JSON-LD를 주입한다.** — SSR 서버 없이도 검색 노출과 링크 미리보기를 지키려고.
- **배포·인증: 같은 도메인과 Devise 세션 쿠키.** Rails가 SPA 정적 파일을 서빙한다. — CORS와 토큰 저장 문제를 없애고 기존 Devise를 재사용하려고.
- **프레임워크: Leptos(CSR)로 확정.** 사용자가 Rust Leptos와 Swift ElementaryUI를 후보로 지정했다. 이후 Dioxus(iOS 겸용)도 검토했지만 "laptos 로 확정"했다. — Leptos는 웹 전용 목표에 맞고 0.8 안정판과 라우터가 있다. ElementaryUI는 0.1.1이고 라우터·fetch가 아직 로드맵 단계다.
- **저장소: 같은 저장소의 `web/`.** — API와 화면 변경을 한 PR로, Docker 빌드도 하나로 유지하려고.
- **첫 범위: 기반 + 기사 목록·태그·상세.** — 전체를 한 스펙에 담기에는 범위가 크다.
- **댓글: "이번에는 읽기만 하고 작성 링크는 기존 Phlex 화면으로 연결"(옵션 c).** 대댓글은 `/posts/:slug`로 보내고, 최상위 댓글은 새 `GET /articles/:slug/posts/new`로 보낸다. — API에 쓰기 경로를 늘리지 않으면서 작성 기능이 빠지지 않게 하려고.
- **롤백은 routes 블록을 되돌리는 것으로 한다. 대체된 Phlex는 후속 PR에서 삭제한다.** — 롤백을 쉽게 하려고. 섹션 3과 함께 승인됐다.
- **로그인·가입·비밀번호 화면과 `/articles/:slug.md` 마크다운 응답도 전환 대상이지만 "지금 당장은 아니다".** — 이번 스펙에서는 기존 Rails 응답을 그대로 두고, 후속 스펙에서 다룬다.
