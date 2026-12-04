# Rails API 백엔드와 Leptos SPA 분리 — 1단계: 기반과 기사 목록·상세

## 배경과 목표

지금은 Rails가 화면 전체를 서버에서 렌더링한다. 화면은 Phlex 뷰·컴포넌트(약 185개 파일)와 Stimulus 컨트롤러 18개로 되어 있다. 이것을 "Rails = API 백엔드, 브라우저 = Leptos SPA" 구조로 **점진 전환**한다.

SPA는 분리가 끝나면 **별도 프로젝트**로 관리하고, **다른 뉴스 서비스의 프런트엔드로도 쓴다**. 형태는 "하나의 SPA, 여러 백엔드"다.

- 하나의 배포는 SPA 하나와 백엔드 하나의 쌍이다.
- SPA 코드는 모든 배포가 같고, 서비스별 설정(이름·로고·토큰·로그인 URL)만 다르다.
- 각 백엔드는 같은 **API 계약(OpenAPI)**을 구현한다. 이 Rails 앱이 첫 번째 구현체다.

그래서 이번 단계부터 SPA는 **`web/` 바깥의 어떤 파일도 참조하지 않는다.** Rails에 대한 지식은 HTTP 계약으로만 갖는다.

### 선행 스펙: 디자인 시스템 개정

분리 작업과 함께 화면·디자인도 개선한다. 순서는 **디자인 시스템을 먼저** 정한다.

1. 별도 스펙 `디자인 시스템 개정`을 진행한다. 내용은 현재 화면 점검, 방향 시안 비교, DESIGN.md 개정, `tokens.css` 반영이다. Phlex 화면은 토큰을 통해 바뀌는 범위까지 함께 바뀐다.
2. 이 스펙(1단계)의 SPA 화면은 개정된 DESIGN.md에 따라 레이아웃까지 새로 만든다.

이 스펙의 화면 구현은 이 PR에서 개정한 `DESIGN.md`를 기준으로 계획한다.

이 스펙은 첫 하위 프로젝트만 다룬다. 범위는 SPA 기반(빌드·서빙·meta 계약·i18n·설정·CI)을 갖추고, 기사 목록·태그·others·상세 화면을 SPA로 대체하는 것이다. 나머지 화면은 이후 스펙에서 같은 방식으로 옮긴다.

### Rails에 계속 남는 것 (전환 대상 아님)

- fedipub/ActivityPub(`/actors`, `/activities` 등): 연합 서버가 직접 조회하는 엔드포인트
- madmin 관리자 화면, OAuth 콜백

### 이번에는 그대로 두지만 이후 전환할 것

- Devise 로그인·가입·비밀번호 화면
- `/articles/:slug.md` 마크다운 응답
- 아직 대체하지 않은 모든 Phlex 화면

## 경계: SPA ↔ 백엔드 계약

SPA가 백엔드에 기대하는 것은 아래 세 가지뿐이다. 다른 뉴스 서비스도 이 셋을 구현하면 같은 SPA를 붙일 수 있다.

1. **같은 출처에서 서빙.** 배포마다 SPA와 `/api/v1`이 같은 출처에 있어야 한다. 백엔드가 직접 서빙하든 리버스 프록시를 거치든 상관없다.
2. **API 계약.** rswag spec이 단일 원천이다. `swagger/v1/swagger.yaml`은 `rswag:specs:swaggerize`로 생성해 커밋한다. 이 파일이 SPA와 다른 백엔드가 읽는 계약 문서다. 기사·댓글·like/boost·account·meta 엔드포인트가 여기에 들어간다.
3. **인증 계약.** SPA는 같은 출처의 HttpOnly 세션 쿠키로 인증한다. JWT 액세스·리프레시 토큰은 다루지 않는다.
   - `GET /api/v1/account`: 로그인 상태면 200과 사용자 정보, 아니면 401.
   - 같은 응답의 `links`(`feed`·`new_article`·`profile`·`settings`·`logout`, 같은 출처 상대 경로)가 SPA 헤더의 계정 링크다. SPA는 이 경로를 하드코딩하지 않는다(1단계-C).
   - 401을 받으면 SPA는 현재 경로·쿼리·프래그먼트를 합친 값을 하나의 `return_to` 쿼리 값으로 URL 인코딩해 `login_url`로 전체 페이지를 이동한다.
   - 1단계의 인증 필수 작업(`/account`, like/boost 생성·삭제)은 `spec/swagger_helper.rb`에 쿠키 세션 security scheme(`cookie_auth`, `in: cookie`)을 추가한 뒤 `security: [{ cookie_auth: [] }, { bearer_auth: [] }]`처럼 서로 다른 객체로 선언한다. 둘 중 하나면 된다. 기사 목록·상세·유사 기사·댓글 읽기와 meta는 공개이며, 로그인 상태면 liked/boosted를 사용자 기준으로 채우므로 `security: [{ cookie_auth: [] }, { bearer_auth: [] }, {}]`(인증 선택)로 선언한다.
   - like/boost 쓰기를 세션 쿠키로 인증할 때 SPA는 본문이 없어도 `Content-Type: application/json` 헤더를 보낸다. 기존 `Api::V1::BaseController`는 JSON 요청과 Bearer 요청을 CSRF 검사에서 면제하고, 그 밖의 쿠키 요청(외부 사이트 HTML 폼이 보낼 수 있는 `application/x-www-form-urlencoded`·`text/plain` 등)은 Rails 기본 CSRF 검사로 `422`가 된다. 교차 출처 JSON 요청은 CORS preflight를 통과해야 하므로 폼 기반 CSRF로 만들 수 없다. 규칙은 `spec/swagger_helper.rb`와 `spec/requests/api/v1/cookie_session_spec.rb`에 기록한다. (1단계-A 구현에서 `X-CSRF-Token`·`403` 안 대신 기존 동작을 계약으로 채택했다.)
   - 로그인·로그아웃 API 계약(`POST /auth/login` 등 쿠키를 설정하는 방식)은 로그인 화면을 전환하는 후속 스펙에서 정한다. 기존 `api/v1/auth`의 JWT 엔드포인트는 그대로 두며 SPA는 쓰지 않는다.

### meta 계약 (SEO)

`GET /api/v1/meta?path=<SPA 경로>`가 경로별 머리말 데이터를 JSON으로 돌려준다.

```json
{
  "lang": "ko",
  "title": "…",
  "description": "…",
  "robots": "index,follow",
  "canonical": "https://…",
  "og": { "type": "article", "image": "…", "published_time": "…", "modified_time": "…" },
  "json_ld": [ { "@context": "https://schema.org", "@type": "NewsArticle", "…": "…" } ]
}
```

- SPA 경로가 아니거나 없는(삭제된) 기사는 HTTP `404`와 `{ "error": "not_found" }`로 응답한다. 셸 서빙 쪽은 HTTP 상태 코드를 그대로 쓴다.
- `lang`·`robots`·JSON-LD `inLanguage`는 요청의 로케일(사용자·쿠키·호스트 순)을, publisher와 canonical은 요청 호스트를 따른다. 셸 서빙 쪽은 공개 호스트(`Host`/`X-Forwarded-Host`)를 그대로 전달하고 사용자 쿠키 없이 호출한다.
- 셸 서빙 쪽(이 Rails 앱, 또는 다른 서비스의 백엔드나 엣지 프록시)은 이 데이터를 `index.html`의 `<!--HEAD-->` 자리에 렌더링해 넣는다. 렌더링 규칙(어떤 태그가 어떤 필드에서 나오는지)도 계약 문서에 적는다.
- SPA도 클라이언트 라우팅으로 경로가 바뀔 때 이 API를 불러 `document.title` 등을 갱신한다.

## 이 Rails 앱의 구현

```
브라우저 ──▶ Rails (같은 도메인)
              ├─ /api/v1/*                 JSON (기존 + 이번 확장, meta 포함)
              ├─ SPA 경로                  SpaController#show
              │   /articles, /others, /tag/:keyword, /articles/:slug
              │     → spa-assets/index.html + <!--HEAD--> 렌더링 + <html lang>
              ├─ /spa-assets/*             SPA 릴리스(dist) 정적 서빙, config.json 포함
              └─ 그 밖의 경로               기존 Rails 화면(Phlex, fedipub, madmin …)
```

SPA 경로 블록은 Rails의 고정 경로(예: `/articles/new`)와 기존 Markdown 핸들러를 보존한다. `/articles/:slug.md`와 확장자 없이 `Accept: text/markdown`을 보낸 요청은 `ArticlesController#show`의 Markdown 응답으로 보낸다. HTML 상세 요청에는 SPA 셸을 제공한다. 고정 경로와 Markdown 라우트를 SPA 상세보다 먼저 평가하고, SPA 상세에는 `format: false`와 점을 제외하는 slug 제약을 두어 기존 범용 `show`보다 먼저 매칭한다.

### meta 생성

- `Api::V1::MetaController`와 `SpaController`는 같은 컨트롤러 concern(`app/controllers/concerns/spa_meta.rb`)을 쓴다(1단계-A 계획의 "스펙과 다르게 정한 점" 1). 이 concern은 경로를 받아 `Data.define` 값 객체를 돌려준다. SpaController는 HTTP로 자기 자신을 호출하지 않고 이 concern을 include해 직접 부른다.
- 기사 상세의 meta 값은 지금 `prepare_article_metadata`와 `Layout::MetaTags`·`Layout::StructuredData`가 만드는 값과 같아야 한다. 해당 로직을 이 concern으로 옮기고, 기존 Phlex 레이아웃도 이 concern을 쓰게 바꿔 중복을 없앤다.
- 번역이 없는 locale에서 noindex를 붙이는 규칙, discarded·없는 기사를 404로 처리하는 규칙은 그대로 유지한다.

### 셸 서빙 (`SpaController`)

- `public/spa-assets/index.html`을 읽는다. production에서는 프로세스당 한 번만 읽어 캐시한다.
- `<!--HEAD-->`에 meta 계약을 렌더링한 결과를 넣고, `<html lang>`을 설정한다.
- 셸에는 CSRF 메타 태그를 넣지 않는다. SPA의 쓰기 요청은 위 인증 계약의 JSON Content-Type 규칙으로 CSRF 검사를 면제받고, 로그아웃은 Devise `sign_out_via = :get`이라 토큰을 읽는 곳이 없다. 그래서 셸 응답에 요청별 비밀값이 없고 캐시 제약도 두지 않는다. (1단계-C 구현에서 "요청별 `csrf_meta_tags` + `private, no-store`" 안 대신 채택했다.)
- 셸의 `<head>`는 기존 레이아웃의 `Components::Layout::MetaTags`(viewport 제외 — 셸 `index.html`의 것을 쓴다)와 `StructuredData`를 `Views::Spa::Head`로 렌더링해 넣는다. 셸 `index.html`에는 description을 두지 않는다(중복 방지). SPA는 클라이언트 라우팅 시 description 태그가 없으면 만든다.
- 테스트 환경은 `config.x.spa_shell_path`로 fixture 셸을 쓴다. 미설정 키는 빈 `OrderedOptions`라 `presence`로 걸러 `public/spa-assets/index.html`로 떨어진다.
- i18n과 서비스 설정은 주입하지 않는다. SPA가 스스로 소유한다.

### 서비스 설정

- 이 배포용 `config.json`은 `config/spa/config.json`에 커밋한다. Docker 빌드에서 `public/spa-assets/config.json`으로 복사한다.
- 담는 값: `service_name`, `logo_url`, `login_url: "/login"`, `api_base: "/api/v1"`, 토큰 CSS 경로.
- 1단계에서도 기존 Rails 로그인 폼은 `return_to`를 인증 완료까지 유지한다. Rails가 검증한 같은 출처의 루트 상대 경로만 허용해 쿼리와 앵커도 복원한다. 외부 URL과 다른 호스트로 해석되는 값은 무시하고, 값이 없거나 유효하지 않으면 기존 Devise 리다이렉트 동작을 유지한다.
- 서비스별 브랜드 토큰은 `config/spa/tokens.css`로 덮어쓴다. SPA는 기본 토큰을 자기 안에 갖고, 이 파일이 있으면 그 값으로 override한다. 1단계에서 실제 override 파일을 읽어 기본 토큰에 합친 뒤, 두 테마 모두에서 `DESIGN.md` §9·§11의 대비 기준을 검증한다.

## API 확장 (`/api/v1`)

| 엔드포인트 | 상태 | 내용 |
|---|---|---|
| `GET /articles`, `/articles/others`, `/articles/tag/:keyword` | 기존 | 그대로 사용 |
| `GET /articles/:slug` | 신규 | 기사 상세. `ArticleSerializer`에 상세 속성을 추가한다(요약 본문, 썸네일 URL, display title 등). liked/boosted 포함 |
| `GET /articles/:slug/similar` | 신규 | 유사 기사 최대 4건. `ArticlesController#similar_articles`를 `app/functions`로 옮겨 HTML과 API가 함께 쓴다 |
| `GET /articles/:slug/markdown` | 신규 | 기사 마크다운(text/markdown). SPA의 마크다운 복사가 쓴다 |
| `GET /articles/:slug/posts` | 신규 | 댓글 목록. 화면 표시 순서(루트 최신순, 답글 오래된순, 같은 시각은 id순)와 depth를 포함하고 `PostSerializer`를 재사용한다. kept만 포함하고 HTML과 같이 `CommentThread::MAX_DEPTH`(1)까지만 내보낸다 |
| `GET /meta?path=` | 신규 | 위의 meta 계약 |
| `GET /account` | 기존 | 인증 계약. 401 동작을 계약에 명시 |
| like/boost 생성·삭제 | 기존 | 그대로 사용 |

- 오류 형식은 `{ "error": "<code>" }`이고, 계약에 명시한다.
- 콘텐츠 locale은 백엔드가 정하고(이 앱은 도메인 기준), 번역된 필드는 응답에 담긴다. 날짜는 ISO8601로 내보낸다.
- `Article`의 AI 요약, embedding, `discarded_at`, `social_post_ids` 구조는 건드리지 않는다. serializer에 읽기 전용 속성만 추가한다.
- 모든 API 엔드포인트에 rswag spec을 둔다. API를 바꾸는 PR에서는 rswag로 `swagger/v1/swagger.yaml`을 다시 생성해 같은 커밋에 넣는다.

## 댓글 작성 경로 (이번 범위는 읽기만)

> **갱신(2026-12-04):** 1단계 이후 SPA가 댓글 작성·답글·삭제를 직접 한다(#1239, `POST/DELETE /api/v1/articles/:slug/posts`). 별도 작성 화면 `GET /articles/:slug/posts/new`와 `comment_url`은 지웠다(#1241). 아래는 1단계 당시 결정으로 남긴다.

- SPA는 댓글을 읽기만 한다.
- 대댓글 "답글" 링크는 `/posts/:slug`로 보낸다. 기존 `Views::Posts::Show`에 있는 `Posts::ReplyForm`이 처리한다.
- 최상위 "댓글 쓰기" 링크는 새 Phlex 화면 `GET /articles/:slug/posts/new`로 보낸다. 이 화면은 기존 `Components::Comments::CommentForm`만 렌더링하고, 로그인이 필요하다.
- `PostsController#create`(기사 댓글)는 HTML 요청이면 작성에 성공한 뒤 `/articles/:slug#comments`로 redirect한다. 기존 turbo_stream 응답은 유지한다.
- `Post`의 `awesome_nested_set` 트리 구조와 답글 동작은 그대로 유지한다. 표시 깊이는 기존 HTML 규칙(루트에만 답글)을 `CommentThread::MAX_DEPTH`로 옮겨 API도 따른다. 서버 쪽 저장 깊이 제한은 도입하지 않는다.
- 이 링크 경로들은 이 백엔드에만 해당하므로 SPA 코드에 하드코딩하지 않는다. API 응답의 링크 필드(`reply_url`, `comment_url`)로 받는다. 값이 없으면 SPA는 작성 링크를 숨긴다.

## Leptos 앱 (`web/`)

`web/`은 독립 프로젝트로 다룬다. `web/` 밖의 경로를 참조하지 않고, 나중에 이 디렉터리를 그대로 떼어 별도 저장소로 옮길 수 있어야 한다.

```
web/
  Cargo.toml          leptos (csr), leptos_router, gloo-net, serde, wasm-bindgen-test(dev)
  Trunk.toml          public_url = "/spa-assets/", dist = "dist"
  index.html          셸 템플릿 (<!--HEAD--> 자리 표시)
  locales/ko.json     UI 문구 + 날짜 포맷 (기본)
  locales/ja.json
  style/tokens.css    기본 시맨틱 토큰 (app/assets/tailwind/tokens.css에서 시작한 사본)
  style/app.css       tokens.css + Tailwind v4
  contract/           응답 fixture JSON (테스트용, rswag 예시 응답과 같은 모양)
  src/main.rs         config.json → i18n → mount + Router
  src/config.rs       런타임 설정 로드 (service_name, logo_url, login_url, api_base, tokens)
  src/api.rs          fetch 래퍼: same-origin 쿠키, {error} → ApiError, 401 → login_url 이동
  src/meta.rs         경로가 바뀔 때 /meta로 document.title 등 갱신
  src/types.rs        Article, ArticleDetail, Post, Pagination, Meta (serde)
  src/i18n.rs         <html lang>으로 locale 선택, t(key), 날짜 포맷
  src/pages/          articles_index.rs, articles_others.rs, articles_tag.rs, article_show.rs
  src/components/     article_card.rs, comment_tree.rs, like_boost_buttons.rs, load_more.rs
```

- 라우트: `/articles`, `/others`, `/tag/:keyword`, `/articles/:slug`(기존 HTML 경로와 같음). `/`(`home#index`)는 이번 범위 밖이다. 다른 경로로 가는 링크는 일반 `<a>`로 두어 전체 페이지를 이동한다.
- 데이터 로딩은 `Resource`, 변경은 `Action`을 쓴다. 목록의 "더 보기"는 이전 응답의 `pagination.next_page` 값을 다음 요청의 `page` 쿼리로 보낸다. 값이 없으면 더 요청하지 않는다.
- 스타일:
  - 시맨틱 토큰 클래스만 쓴다.
  - v4 유틸리티 명칭을 쓴다.
  - 인라인 style을 쓰지 않는다.
  - 다크 모드는 루트 `theme-dark` 클래스로 처리한다.
  - 화면 구성과 접근성은 개정된 `DESIGN.md`를 따른다. 기존 RubyUI 클래스 조합을 그대로 옮기지 않는다.
  - 서비스별 테마는 토큰 override만으로 바뀌어야 한다.
- 아이콘은 Hero 아이콘 SVG를 쓴다.
- 토큰 사본에 관한 shortcut: 점진 전환 동안 Phlex 화면과 SPA가 같은 토큰을 각자 따로 갖는다. 토큰을 바꿀 때는 두 파일을 같은 PR에서 함께 고친다. Phlex 전환이 끝나면 `app/assets/tailwind/tokens.css`를 삭제한다.

### UI 문구 소유권

- SPA의 UI 문구는 `web/locales/*.json`이 원본이다. Rails의 `config/locales/ko.yml`은 Rails가 렌더링하는 화면과 API가 돌려주는 메시지에만 쓴다.
- AGENTS.md의 "새 번역 키는 ko.yml" 규칙에 예외를 추가한다: "SPA 문구는 `web/locales/ko.json`에 추가한다."

## 테스트

Rails는 AGENTS.md에 따라 RED→GREEN, PostgreSQL 기준으로 검증한다.

- **Rails**
  - rswag request spec: `articles#show`, `similar`, `posts`, `meta`, `account`의 401. 404, discarded, 비로그인 상태의 liked=false를 확인한다.
  - `SpaMeta` concern: 기사 상세의 title, description, OG, JSON-LD, noindex 값이 계약대로 생성되는지 확인한다. (2026-12-04: Phlex `ArticlesController#show` HTML 화면은 삭제됨)
  - `SpaController`: `<!--HEAD-->` 렌더링, `<html lang>`, 없는 slug의 404. 셸은 fixture를 쓴다. 확장자 없는 기사만 셸로 가고 `.md`는 기존 응답을 유지하는지 확인한다.
  - 세션 쿠키 쓰기는 JSON Content-Type이면 성공하고, 폼이 보낼 수 있는 Content-Type(form-urlencoded, text/plain)이나 Content-Type 없는 요청은 422로 거부되는지 확인한다(`spec/requests/api/v1/cookie_session_spec.rb`).
  - Rails 로그인 후 같은 출처의 `return_to`는 쿼리·앵커까지 복원되고 외부 목적지는 무시되는지 확인한다.
  - 기사 댓글 작성·답글·삭제는 API request spec(`spec/requests/api/v1/article_comments_spec.rb`)과 wasm 테스트(`web/tests/web.rs`의 댓글 폼·목록)로 확인한다. (2026-12-04: 별도 작성 화면 `GET /articles/:slug/posts/new`는 #1241에서 삭제됐고, 그 경로가 404인지는 `test/controllers/posts_controller_test.rb`가 확인한다)
  - 대체된 경로의 기존 Phlex HTML 테스트는 SPA 셸 테스트로 옮긴다.
- **계약 검사**
  - 백엔드: rswag request spec이 실제 응답을 계약 스키마로 검증한다.
  - SPA: `contract/` fixture가 SPA 타입과 호환되는지만 역직렬화 테스트로 확인한다.
  - Rails CI는 실제 응답과 커밋된 fixture의 상태·키·JSON 타입 및 OpenAPI 스키마 일치를 확인한다. API 응답 모양을 바꾸는 PR은 fixture도 다시 기록한다. 저장소 분리 뒤의 계약 버전 정책은 후속 범위다.
- **Leptos**
  - `cargo test`: `api.rs`(오류 매핑, 401 → `login_url`), `config.rs`, i18n 조회와 날짜 포맷, 댓글 depth 배치를 검사한다.
  - `contract/` fixture JSON이 `types.rs`로 역직렬화되는지 검사한다. 실제 응답과 fixture의 비교는 Rails 쪽 계약 검사에서 수행한다.
  - 핵심 컴포넌트 두세 개는 `wasm-bindgen-test`로 확인한다.
- **수동 점검**: 목록 → 태그 → 상세 → 좋아요/부스트 → 댓글·답글 링크 흐름, 그리고 OG 미리보기(셸 소스)를 확인한다.
- E2E 자동화는 이번 범위에 넣지 않는다.

## CI·배포

- **CI**
  - `web` job: `working-directory: web`에서 `cargo fmt --check`, `cargo clippy -- -D warnings`(호스트·wasm32), `cargo test`, `wasm-pack test --headless --chrome`, `trunk build --release`를 실행한다.
  - `bin/rake quality`, packwerk, sorbet은 그대로 돌린다. `SpaController`·`MetaController`와 컨트롤러 concern인 `SpaMeta`는 presentation 층이다.
- **Docker**: `rust` builder stage를 추가한다.
  - `web/`만 복사해 `trunk build --release`를 실행한다.
  - 결과 `web/dist`와 `config/spa/*`를 최종 이미지의 `public/spa-assets`로 복사한다.

## 롤백과 정리

- SPA 경로 전환은 `config/routes.rb`의 한 블록에 모은다. (초기 전환 시에는 이 블록만 제거해 Phlex로 롤백할 수 있었으나, 아래 갱신 이후 대체된 Phlex 화면을 삭제해 롤백은 PR revert로 한다.) feature flag는 두지 않는다.
- 대체된 `Views::Articles::Index/Others/Tagged/Show`와 그 화면에서만 쓰는 컴포넌트는 운영에서 안정된 것을 확인한 뒤 후속 PR에서 삭제한다.
  - **갱신(2026-12-04):** `Others`·`Tagged`·`Show`와 상세 전용 컴포넌트(`Components::Articles::Show::*`)를 지웠다. 이제 롤백은 블록 삭제가 아니라 PR revert로 해야 한다(블록만 지우면 `/articles/:slug` 301 루프와 `others_path`·`tag_path` `NameError`가 발생한다). `Views::Articles::Index`는 검색어가 있는 목록이 계속 쓰므로 남긴다. `articles#show`는 `.md` 응답만 하고, HTML 요청은 SPA 상세 경로로 301 리다이렉트한다.
- AGENTS.md에 다음을 추가한다.
  - SPA로 대체된 경로의 화면은 `web/`(Leptos)에서 작성한다.
  - `web/`은 바깥을 참조하지 않는다.
  - SPA 문구는 `web/locales`에 둔다.
  - 디자인 토큰·접근성 규칙은 동일하게 적용한다.

## 범위 밖 (후속 스펙)

- 나머지 화면의 SPA 전환과 Phlex 삭제
- SPA에서 댓글·블로그 작성
- 로그인·가입·비밀번호 화면의 SPA 전환과 쿠키 기반 로그인 API 계약
- `/articles/:slug.md` 마크다운 응답의 전환
- `web/`을 별도 저장소로 떼어내기, SPA 릴리스와 버전 관리, 계약 버전 정책과 계약↔fixture 자동 검사
- 두 번째 뉴스 서비스 백엔드의 계약 구현
- E2E 테스트 자동화
- iOS 앱

## Decisions

- **전환 방식: 점진 전환.** API를 화면 단위로 넓히면서 SPA가 경로를 하나씩 대체하고, 대체가 끝난 경로의 Phlex는 삭제한다. — 서비스를 멈추지 않으려고, 두 UI를 오래 병행 유지하지 않으려고.
- **SEO: 셸 HTML에 경로별 meta를 주입한다.** — SSR 서버 없이 검색 노출과 링크 미리보기를 지키려고.
  - 이후 "백엔드가 meta 계약만 구현"으로 구체화했다. 백엔드는 `GET /api/v1/meta`를 구현하고, 셸 서빙 쪽이 그 결과를 `index.html`에 끼워 넣는다. 이 Rails 앱은 셸도 직접 서빙한다. — 여러 백엔드가 같은 SPA를 쓸 수 있게 하려고.
- **배포·인증: 같은 도메인과 Devise 세션 쿠키. Rails가 SPA 정적 파일을 서빙한다.** — CORS와 토큰 저장 문제를 없애려고.
  - 이후 "같은 출처 HttpOnly 쿠키"를 백엔드 공통 인증 계약으로 확정했다. — 토큰이 JS에 노출되지 않는다.
- **프레임워크: Leptos(CSR)로 확정.** 사용자가 Rust Leptos와 Swift ElementaryUI를 후보로 지정했다. 이후 Dioxus(iOS 겸용)도 검토했지만 "laptos 로 확정"했다. — 웹 전용 목표에 맞고 0.8 안정판과 라우터가 있다.
- **저장소: 지금은 같은 저장소의 `web/`에 둔다.** — API와 화면 변경을 한 PR로 묶으려고. 분리는 아래 결정을 따른다.
- **첫 범위: 기반 + 기사 목록·태그·상세.** — 전체를 한 스펙에 담기에는 범위가 크다.
- **댓글: "이번에는 읽기만 하고 작성 링크는 기존 Phlex 화면으로 연결"(옵션 c).** — API에 쓰기 경로를 늘리지 않으면서 작성 기능이 빠지지 않게 하려고. 링크는 API 응답 필드로 받는다(백엔드 독립성).
- **롤백은 초기 전환 중 routes 블록을 되돌리는 것으로 하고, 대체된 Phlex는 후속 PR에서 삭제한다(삭제 이후 롤백은 PR revert).** — 전환 중 롤백을 쉽게 하려고.
- **로그인·가입·비밀번호 화면과 `/articles/:slug.md` 마크다운 응답도 전환 대상이지만 "지금 당장은 아니다".** — 후속 스펙에서 다룬다.
- **"web SPA 프런트엔드는 분리가 완료되면 별도 프로젝트로 관리되고 다른 뉴스 서비스의 프런트엔드가 될 것이다."** 형태는 "하나의 SPA, 여러 백엔드"다. — 그래서 `web/`은 바깥을 참조하지 않는다. 계약은 OpenAPI와 meta·인증 계약으로 정의하고, UI 문구·토큰·서비스 설정은 SPA가 소유한다.
- **swagger는 rswag로 생성한다.** — 사용자 지시: "swagger 는 rswagger 로 생성하면 된다". 계약의 원천은 rswag spec이다.
- **"gitignore 에서 swagger.yaml 을 제거".** 생성한 `swagger/v1/swagger.yaml`을 커밋한다. — 저장소를 분리한 뒤에도 SPA와 다른 백엔드가 읽을 계약 문서가 저장소에 남아 있어야 하기 때문이다.
- **"프런트엔드 분리 작업을 하면서 화면, 디자인 개선도 같이 한다".** 진행은 "디자인 시스템 먼저"다. 토큰·DESIGN.md 개정을 별도 선행 스펙으로 진행하고, SPA 화면은 새 규칙으로 새로 만든다. — 전환 기간에도 Phlex와 SPA 화면의 일관성을 유지하려고.
- **디자인 방향은 "함께 정하기".** 현재 화면을 점검하고 시안 2~3개를 목업으로 비교해 고른다.
- **1단계-C 검색 UI: "검색은 Rails 화면 유지"** — 검색어가 있는 `/articles?search=…`(검색어 제안·Google 탭 포함)는 기존 Phlex 화면이 계속 맡고, 검색어 없는 목록·태그·others·상세만 SPA로 전환한다. SPA 헤더 검색창은 일반 GET form(전체 페이지 이동). — 검색 기능 전체(제안 API·Google CSE)를 옮기는 비용을 라우트 전환과 분리하려고. 검색 SPA화는 후속 스펙.
- **1단계-C에 SPA 헤더의 로그인 상태 항목(피드·글 등록·사용자 메뉴, `/account` 연동)을 포함한다.** — 라우트를 넘기면 로그인 사용자가 SPA 화면에서 계정 기능을 찾지 못하게 되므로 전환과 함께 넣는다.
