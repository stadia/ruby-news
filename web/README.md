# web — SPA 프런트엔드 (Leptos CSR)

이 디렉터리는 독립 프로젝트다. `web/` 밖의 파일을 참조하지 않는다. 백엔드와는 HTTP 계약(`/api/v1`, meta 계약, 같은 출처 세션 쿠키)으로만 연결된다.

## 준비

```bash
rustup target add wasm32-unknown-unknown
brew install trunk wasm-pack
```

## 개발 서버

저장소 루트에서 `bin/dev-spa`를 실행하면 `bin/dev`(Rails, Tailwind watch)에 `trunk watch --dist ../public/spa-assets`를 더해 함께 띄운다. 운영과 같이 `http://localhost:3000` 하나로 접속한다. SPA 경로는 Rails가 빌드된 셸을 주고, 나머지 경로는 기존 Rails 화면이 그린다. `web/`을 고치면 다시 빌드되니 새로고침하면 된다.

- 첫 빌드가 끝나기 전에는 `public/spa-assets`에 셸이 없어 SPA 경로가 `ShellError`(500)를 낸다. `spa |` 로그에 `✅ success`가 나온 뒤 접속한다.
- 빌드가 실패해도 Rails는 계속 돌고 이전 셸을 서빙한다. 고친 내용이 안 보이면 먼저 `spa |` 로그의 `ERROR`를 확인한다.

SPA만 따로 띄우려면 다음과 같이 한다.

```bash
trunk serve --port 8080 --public-url /
```

- 이 개발 서버는 모든 경로에 셸을 준다. 그래서 SPA에 없는 경로(`/`, `/terms` 등)는 "찾을 수 없는 페이지"로 보인다. 전체 화면을 확인할 때는 `bin/dev-spa`를 쓴다.
- `/api/v1/*`은 `http://localhost:3000`(Rails)으로 프록시한다(`Trunk.toml`).
- 이 디렉터리의 `config.json`은 개발용(`trunk serve`, `bin/dev-spa`)이다. 배포용 설정은 `config/spa/config.json`이다.
- `config.json`의 `footer`(`social_links`·`legal_links`·`copyright_year`)는 푸터 링크다. 서비스마다 달라 UI 문구가 아니라 설정에 둔다. `icon`은 `mastodon`·`x`·`github`·`slack`·`discord`·`rss`를 안다. 두 `config.json`의 `footer`가 같은지와 내부 경로가 Rails 라우트인지는 `test/config/spa_config_test.rb`가 검사한다.
- 배포는 Dockerfile `web` stage가 `trunk build --release`를 실행하고 결과를 `public/spa-assets`에 넣는다.
- 알려진 제약: 목록 API는 keyset 페이지네이션이라 예전 Rails 목록의 `?page=N` 링크는 SPA에서 첫 페이지로 열린다(오류 없음, canonical에 쿼리가 없어 색인 영향 없음).
- `config/spa/*`가 dist의 `config.json`을 덮어쓴다.
- Rails는 첫 요청의 셸 `<!--HEAD-->`를 `SpaMeta`로 직접 채운다. 이후 클라이언트 이동은 같은 데이터의 `GET /api/v1/meta` 계약을 이용한다. 다른 서비스도 같은 경로(`/spa-assets/`)로 dist와 설정을 서빙한다.
- Rails의 Google 태그는 운영 호스트(`ruby-news.dev`, `ruby-news.jp`)에서만 로드되어 첫 방문을 `config`로 기록하고, SPA 내부 이동은 `page_view`를 별도로 보내지 않고 두 GA4 웹 스트림의 향상된 측정("브라우저 방문 기록 이벤트에 따른 페이지 변경")에 맡긴다. 알려진 제약: 저장소 밖 GA4 스트림 설정에서 이 옵션이 꺼지면 SPA 내부 이동 조회수가 오류 없이 누락된다. 배포 전후 점검 절차는 `docs/quality/ga4-article-views.md`를 따른다.
- `Trunk.toml`의 `/spa-assets/` 개발 프록시는 포트 8080을 바라본다. 포트를 바꾸면 이 프록시 주소도 함께 바꿔야 한다.
- 개발 서버는 루트(`/`)에서 띄운다. release 빌드의 자산 경로는 `/spa-assets/`다.
- 로그인이 필요한 동작(좋아요·부스트)은 Rails(`http://localhost:3000/login`)에서 로그인하면 같은 `localhost` 쿠키로 동작한다.

## 검증

```bash
cargo fmt --check
cargo clippy --all-targets -- -D warnings
cargo clippy --target wasm32-unknown-unknown --all-targets -- -D warnings
cargo test                                      # 단위·계약 테스트
wasm-pack test --headless --chrome --test web   # 컴포넌트 브라우저 테스트
trunk build --release                           # dist/
python3 scripts/check_built_css.py              # 빌드된 CSS 표시 상태·넘침 검증
```

## 계약 fixture

`contract/*.json`은 백엔드의 실제 응답이다. CI는 응답 상태, OpenAPI 스키마, fixture의 키와 JSON 타입을 비교한다. API 응답 모양이 바뀌면 저장소 루트에서 다시 만든다.

```bash
SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb
```

## 규칙

- UI 문구는 `locales/{ko,ja}.json`에 추가한다. 두 파일의 키는 같아야 한다(`cargo test`가 검사).
- 색은 시맨틱 토큰 클래스만 쓴다. `style/tokens.css`는 Rails `app/assets/tailwind/tokens.css`의 사본이다. 토큰을 바꿀 때 두 파일을 같은 PR에서 고친다.
- 인라인 style을 쓰지 않는다. 다크 모드는 루트 `theme-dark` 클래스(`dark:` variant)로 처리한다.

## 다른 서비스에 붙이기

SPA는 설정(`config.json`)만으로 브랜딩과 푸터를 바꾼다. 도메인(기사·글·댓글·프로필·피드)이 같은 백엔드라면 설정만으로 충분하고, 다른 도메인이면 아래 계약을 구현해야 한다.

### 1. 런타임 설정 (`Config`, `src/config.rs`)

| 키 | 용도 |
|---|---|
| `service_name`, `logo_url` | 헤더·푸터의 서비스 이름과 로고 |
| `service_subtitle` | 서비스 이름 옆 부제(로케일 코드 → 문구) |
| `home_heading` | 홈 화면 스크린리더 제목(`h1.sr-only`, 로케일 코드 → 문구). 생략하면 기본 로케일 문구를 쓴다 |
| `search` | `google_cse_id`(Google CSE ID, `null`이면 Google 검색 탭 숨김)·`gname_prefix`(생략 시 `service_name` 기반 생성) |
| `docs` | 정적 문서(`/about`·`/privacy-policy`·`/terms`)의 `overrides`(`docs.*` 키별 덮어쓰기, `%{service_name}` 치환)·`contacts`(연락처 링크 목록). 아래 "정적 문서" 참고 |
| `login_url`, `api_base` | 로그인 이동처(쿼리는 넣어도 되지만 `return_to`는 SPA가 붙이므로 넣지 않는다), API 접두사(기본 `/api/v1`) |
| `tokens_css` | 브랜드 토큰 override 스타일시트 URL. 서버가 셸 head에 직접 실으면 생략한다(아래 "브랜드 토큰 variation") |
| `footer` | `social_links`·`legal_links`·`copyright_year`. `icon`은 `mastodon`·`x`·`github`·`slack`·`discord`·`rss` |
| `features` | `federation`·`blog` 기능 켜기/끄기. 키가 없으면 켜진다(아래 "기능 토글") |

읽는 순서:

1. 셸 head의 `meta[name=spa-config]`(서버가 JSON을 싣는다)
2. 없으면 `/spa-assets/config.json`을 요청한다

키를 바꾸면 `Config`도 함께 바꾼다. 어긋나면 SPA가 조용히 config.json 요청으로 되돌아간다.

#### 정적 문서 (`docs`)

- 문구는 한국어 한 벌이다. 문서 전체가 `lang="ko"`이고 `overrides`의 값은 모든 로케일에 똑같이 쓰인다. 다른 언어로 덮어쓰면 스크린리더가 한국어로 잘못 읽는다.
- 값 안의 `%{service_name}`은 서비스 이름으로, 개인정보처리방침 절 제목의 `%{n}`은 화면에 보이는 절 순서로 바뀐다.
- `contacts`를 생략하면 Ruby-News 연락처를 그린다. `href`는 `http(s)://`와 `mailto:`만 링크가 되고, 나머지는 문구만 보인다.
- `contacts`가 빈 배열이면 연락처 절과 "아래 연락처로 문의" 안내를 숨긴다. 이때는 `docs.privacy.s7.p2`를 덮어써 실제 문의 방법을 적는다. 덮어쓴 문구는 연락처가 없어도 보인다.

#### 기능 토글 (`features`)

```json
"features": { "federation": false, "blog": true }
```

옛 키 `features.feed`는 더 이상 읽지 않는다. `"feed": false`로 피드를 끄던 배포는 이 버전을 배포하기 전에 `"federation": false`로 바꾼다. 바꾸지 않으면 오류 없이 무시되고 연합 기능이 모두 켜진다.

두 토글은 독립이다. 연합을 끄고 블로그만 켜도 된다. 좋아요·댓글(답글)은 어느 토글과도 무관하게 남는다. 꺼진 기능의 화면은 "찾을 수 없는 페이지"를 그리고, 다른 화면의 진입점은 숨긴다.

| 토글 | 꺼지면 NotFound | 꺼지면 숨거나 바뀌는 것 |
|---|---|---|
| `federation` | `/feed`, `/posts/:slug`, `/@:username/{posts,boosts,followers,following}` | 헤더 피드 링크, 프로필 글·부스트·팔로워·팔로잉 탭(`/@:username`은 댓글 탭으로 열린다), 프로필 카드의 팔로우 검색·팔로워/팔로잉 수·연합 주소, 기사·글의 부스트 버튼, 원격 작성자의 `/actors/:id` 링크(이름만 평문 표시), 카드의 `/posts/...` 시간 퍼머링크는 평문 `<time>`으로 바뀐다. 블로그 상세·편집기의 "피드로 돌아가기"는 작성자 블로그·블로그 관리로 바뀐다 |
| `blog` | `/account/blog`, `/blog_posts/new`, `/blog_posts/:id/edit`, `/@:username/blog`, `/@:username/blog/:slug` | 프로필 블로그 탭, 최근 블로그 글 사이드바, 작성창의 "블로그" 버튼, 계정 편집의 블로그 글 관리 링크, 카드의 블로그 제목·"원문 읽기"·시간 퍼머링크(평문 표시) 및 소유자 수정 링크 |

주소를 직접 열면 백엔드의 접근 제한이 SPA보다 먼저 적용된다. Ruby-News(`SpaController`)에서는 꺼진 기능이라도 로그인 전용 화면(`/feed`, `/account/blog`, `/blog_posts/new`, `/blog_posts/:id/edit`, `/@:username/{followers,following}`)을 비로그인으로 열면 로그인 화면으로, 남의 팔로워·팔로잉 탭은 그 사람의 프로필로 이동한다. NotFound는 이 제한을 통과한 요청과 SPA 안에서 이동한 경우에 그린다.

토글은 SPA 화면만 다룬다. 백엔드의 API·라우트와 서버가 내려 주는 데이터(좋아요·부스트 수, 댓글의 원격 호스트, `fediverse:creator` meta 등)는 그대로이며, 카드에 섞여 내려온 비활성 라우트 퍼머링크만 링크 대신 평문으로 그린다. 기능을 끈 서비스는 백엔드에서도 해당 API를 막거나 두지 않는다.

참고로 블로그 관리 화면(`/account/blog`)의 "새 블로그 글 작성" 링크와 편집기를 떠날 때 진행 중인 저장 완료를 기다린 뒤 목록을 불러오는 동작(최대 5초 대기 후 진행)은 `features` 설정과 무관하게 모든 배포에 적용된다.

### 2. 설정 밖에서 맞춰야 하는 것

- **API 계약**: `/api/v1`의 `home`, `sidebar`, `articles`, `posts`, `auth`, `account`, `blog_posts`, `blog_drafts`, `meta` 등. 경로와 응답 모양은 `swagger/v1/swagger.yaml`과 `contract/`, `src/types.rs`에 고정돼 있다. `api_base`는 접두사만 바꾼다.
- **같은 출처 세션 쿠키**: 인증은 쿠키 기반이다. 셸과 API는 같은 출처여야 한다.
- **라우트**: `src/app.rs`에 고정돼 있고 링크 약 100곳이 경로를 하드코딩한다. 메일 확인(`/confirmation`)과 OAuth 설치(`/:provider/install`) 같은 서버 화면은 백엔드가 받는다.
- **코드에 박힌 Ruby-News 요소**: `meta.rs`의 canonical 처리. 검색 탭·Google 검색·홈 제목·정적 문서는 `config.json`의 `service_name`, `home_heading`, `search`, `docs`로 바꿀 수 있다.
- **문구**: `locales/{ko,ja}.json`. 서비스별 문구는 직접 고친다.

### 3. 셸 meta 계약

필수 meta는 없다. 최소 구성은 정적 셸 HTML, `/spa-assets/config.json`, 같은 출처의 `/api/v1`과 세션 쿠키다. 로그인 상태와 사용자 정보는 `GET /account`로 받는다.

| meta | 없으면 | 필요한 경우 |
|---|---|---|
| `spa-config` | `/spa-assets/config.json`을 요청한다 | 선택 |
| `spa-session` (`user`) | 계정 항목 자리를 미리 못 잡고 `GET /account` 응답으로 그린다 | 선택(깜빡임 완화 힌트) |
| `spa-flash` | 서버 리다이렉트 알림이 안 나온다 | 알림을 쓸 때 |
| `spa-oauth`, `csrf-param`, `csrf-token` | OAuth 버튼이 안 그려진다(warn 로그) | 소셜 로그인. 요청마다 값이 달라 서버가 셸 렌더링 시점에 싣는다 |
| `csrf-token` | multipart `PATCH`(아바타)에 CSRF 토큰을 못 싣는다 | `/account/edit`. 서버가 CSRF를 다른 방식으로 검증하면 필요 없다 |

`csrf-token`·`spa-oauth` meta는 셸 head에서만 읽는다. 정적 호스팅으로 가려면 이 값을 API로 받는 경로를 SPA에 추가해야 한다.

## 브랜드 토큰 variation

서비스마다 브랜드 색이 다르므로 토큰 variation을 서비스별 파일로 나눈다.

### 구조 (`style/tokens.css`)

- `--brand-primary`, `-hover`, `-light`, `-dark`, `-deep` 다섯 개가 브랜드 원색이다(OKLCH, 현재 green 계열).
- `--semantic-*` 토큰이 이 원색을 참조한다. 컴포넌트는 시맨틱 토큰 클래스만 쓴다.
  - 다크(`:root`, `.theme-dark`): 링크·강조에 `-light`, 버튼 배경에 `-dark`/`-deep`.
  - 라이트(`.theme-light`): 링크·강조·`brand`에 `-dark`/`-deep`.
- 따라서 대개는 원색 다섯 개만 override하면 다크·라이트 시맨틱 매핑이 따라온다. 그래도 대비가 모자라면 브랜드 시맨틱 매핑도 override한다(아래 "주의").

### 적용 방식

서비스 하나는 override CSS 파일 하나다. SPA 코드는 건드리지 않고, 파일을 아래 둘 중 **한 가지** 방법으로 싣는다(둘 다 쓰면 같은 파일이 두 번 붙는다).

- **서버가 셸을 렌더링하면(권장)** `<!--HEAD-->` 자리에 `<link rel="stylesheet" href="...">`를 싣는다. 첫 화면부터 서비스 색으로 그린다.
- **정적 셸이면** `config.json`의 `tokens_css`에 URL을 적는다. WASM이 뜬 뒤 `<link>`가 붙으므로(`app.rs`의 `install_tokens_css`) 기본 색이 먼저 보일 수 있다.

override는 `@layer` **밖에** 선언한다. 원색과 글꼴은 `:root`에 둔다. 기본 토큰은 `@layer base` 안에 있어 로드 순서와 무관하게 override가 이긴다. `@layer base` 안에 쓰면 `<!--HEAD-->`에 실은 파일이 뒤에 오는 기본 토큰에 진다.

```css
/* 예: /brand/tokens.css */
:root {
    --brand-primary: oklch(...);
    --brand-primary-hover: oklch(...);
    --brand-primary-light: oklch(...);
    --brand-primary-dark: oklch(...);
    --brand-primary-deep: oklch(...);
}

/* 필요할 때만: 다크에서 hover 매핑을 바꾼다. 라이트는 .theme-light, .light에 쓴다. */
:root:not(.theme-light, .light) {
    --semantic-link-hover: var(--brand-primary-hover);
    --semantic-accent-text-hover: var(--brand-primary-hover);
}
```

### variation을 만들 때 주의

- 서비스가 바꿀 수 있는 것은 브랜드 원색 다섯 개, 브랜드 시맨틱 매핑, 글꼴(`--app-font-sans`), 로고(`config.json`의 `logo_url`)다(`DESIGN.md` §11 "Service Theme Contract").
- 바꿀 수 있는 시맨틱 매핑은 `--semantic-brand`, `--semantic-link`, `--semantic-accent-text`, `--semantic-brand-solid`와 뒤 셋의 `-hover`다. 테마마다 값이 다르므로 바꿀 테마의 선택자 안에 선언한다. `:root`에 쓰면 두 테마가 모두 바뀐다.
- 그 밖의 `--semantic-*`, `--neutral-*`, 상태색, spacing, radius, shadow, 타이포 크기는 override하지 않는다.
- 원색 다섯 개는 용도가 다르다. 다크 모드 링크 대비는 `-light`, 라이트 모드 링크와 버튼 대비는 `-dark`/`-deep`가 맡으므로 두 모드 모두에서 대비(`DESIGN.md` §9)를 확인한다. 쌍 목록은 `test/assets/brand_contrast_test.rb`에 있다.
- `--app-font-sans`는 한국어 글리프를 지원하는 글꼴로 지정한다.
- `style/tokens.css`는 Rails `app/assets/tailwind/tokens.css`의 사본이다. **기본 토큰**을 바꾸면 두 파일을 같은 PR에서 고친다. 서비스별 override 파일은 이 동기화 대상이 아니다.
