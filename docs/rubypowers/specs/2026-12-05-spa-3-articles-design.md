# SPA 3단계 — 기사 영역 마무리(검색·등록)

## 배경과 목표

1단계에서 기사 목록·태그·others·상세를, 2단계에서 홈(`/`)을 SPA(`web/`, Leptos)로 옮기고 대체된 Phlex를 지웠다(#1242·#1245·#1246). 기사 영역에는 Rails 화면이 두 개 남았다.

- 검색어가 있는 목록: `/articles?search=…`(`ArticlesController#index` + `Views::Articles::Index`). Ruby-News 탭과 Google 탭이 있다.
- 기사 등록: `/articles/new`(`#new` + `Views::Articles::New`)와 `POST /articles`(`#create`).

사용자 요청은 "기사와 관련된 것들을 완전히 옮긴다"이다. 이 단계가 끝나면 기사 영역의 화면은 모두 SPA가 그리고, 기사 화면 전용 Phlex 뷰·컴포넌트는 남지 않는다.

1단계 스펙(`2026-12-01-rails-api-spa-split-design.md`)의 경계(같은 출처, OpenAPI, 쿠키 인증, meta 계약)와 AGENTS.md의 SPA 규칙을 그대로 따른다.

## 목표 / 비목표 / 반목표

**목표**
- `/articles?search=…`(두 탭 모두)와 `/articles/new`를 SPA 셸이 응답하고 SPA가 그린다.
- 검색 결과는 지금처럼 **관련도 순**이고, 페이지 번호로 넘긴다(사용자 결정 A).
- 검색 결과가 없으면 지금처럼 비슷한 기사 제목을 추천한다.
- 기사 등록은 SPA 폼 → JSON API로 처리하고, 결과(등록·중복·폐기·검증 실패·한도 초과)를 지금과 같은 문구로 알린다.
- 대체된 Phlex 뷰·컴포넌트·Stimulus 컨트롤러와 Rails 액션을 지운다.

**비목표**
- `/articles/:slug.md`(마크다운 응답). 화면이 아니라 응답이므로 `ArticlesController#show`에 그대로 둔다.
- 검색 품질(하이브리드 검색 가중치·후보 수) 변경. 후보를 고르는 방식은 지금과 같다.
- 화면 디자인 변경. Phlex 화면의 구성과 순서를 그대로 옮기고, 토큰과 접근성만 DESIGN.md를 따른다.
- 프로필·블로그·연합 화면 전환. 거기서 쓰는 `Components::Pagination`·`Components::Articles::Article`은 남긴다.

**반목표 (기술적으로 동작해도 실패로 본다)**
- 검색 결과의 순서나 후보 집합이 지금 Rails 화면과 달라지는 것.
- 검색 때문에 목록 API(`GET /api/v1/articles`)의 응답 모양이 파라미터에 따라 바뀌는 것.
- 등록 API가 지금보다 느슨해지는 것(로그인 없이 등록, 레이트리밋 빠짐, CSRF 면제 범위 확대).
- 등록 실패 문구가 지금보다 덜 구체적이 되는 것(예: 폐기된 URL과 부분 중복을 같은 문구로 뭉뚱그림).

## 지금의 동작 (기준)

### 검색 `GET /articles?search=…`
- 검색어는 앞뒤 공백을 지우고 100자에서 자른다(`SEARCH_TERM_MAX_LENGTH`). 비면 검색이 아니다.
- `source=google`이면 Google 탭이다. 그 밖의 값이나 값이 없으면 Ruby-News 탭이다.
- **Ruby-News 탭**
  - `Articles::Search.index_html` → `Articles::Query.html_candidate_scope`. `Articles::HybridSearch.run(query:, limit: page_size * PAGE_FACTOR)`가 고른 id 순서(`in_order_of`)대로 정렬한다. 지금 `page_size`는 `Pagy::DEFAULT[:items] || 10`이다. *(이력 문서: 후보 수 50건 제한은 `#1355`로 대체됨)*
  - offset 페이지네이션, 페이지당 `Pagy::OPTIONS[:limit]`(15)건.
  - 결과가 없고 검색어가 있으면 `Articles::Search.suggest`(pg_bigm 유사도, 최대 5개, 로케일별 제목)로 추천어를 만든다.
  - 화면: h1(`articles.index.heading`) → 탭(`SearchTabs`) → 건수(`articles.index.count` + 검색어) → 모바일 태그 → (결과 없음 + 추천어 상자) → 기사 카드 → 페이지 이동 / 데스크톱 사이드바(최근 블로그 글, 태그).
  - ItemList 구조화 데이터를 낸다. `cacheable_page!`가 걸려 있다.
- **Google 탭**: 탭 아래 설명 문구, 로딩 문구, Google CSE 결과 영역, 오류 문구. `google_search_controller.js`가 `https://cse.google.com/cse.js?cx=119e8b7b7b2f64488`를 한 번만 불러온다. 10초 안에 안 되면 오류 문구를 보인다. 연결이 끊기면 CSE 요소를 정리한다.
- 라우트: `config/routes.rb` SPA 블록의 `search` 제약 때문에 검색어가 있는 `/articles`는 Rails가 받는다.

### 등록
- `GET /articles/new`: 로그인 필수(`authenticate_user!`). URL 입력 하나, 제출 버튼, "목록으로" 링크.
- `POST /articles`
  - 레이트리밋: 회원별 시간당 5건, 전체 시간당 30건(`GLOBAL_CREATE_LIMIT`). 예외 대상은 `rate_limit_exempt?`가 정한다.
  - `Articles::Submission.save_submitted(article, user_id:)`의 결과에 따라 갈린다.
    - `:created` → 등록자가 좋아요, `ArticleJob.perform_later`, 상세로 리다이렉트 + `articles.create.success`
    - `:duplicate` → 살아 있는 기존 기사가 있으면 그 상세로 + `articles.create.already_exists`. 아니면 `discarded_url` 또는 `submit_conflict` 오류와 함께 폼을 다시 그린다.
    - `:discarded` → `discarded_url` 오류
    - `:invalid` → 검증 오류. `origin_url` taken은 `partial_duplicate`로 바꾼다.
  - 한도 초과는 HTML이면 이전 화면으로 돌아가며 `posts.rate_limit_exceeded` alert를 띄우고, JSON이면 429 `{ error: "Rate limit exceeded" }`를 준다.

## 접근 방식 (사용자 결정)

### 검색 API: 검색 전용 엔드포인트 (결정 1-가)
- `GET /api/v1/articles/search?q=…&page=N`를 새로 만든다.
- 목록 API(`GET /api/v1/articles`)는 keyset 목록 전용으로 남기고, 지금 받는 `search` 파라미터와 `Articles::Query.index_json(search)`·`json_candidate_scope`를 지운다. 저장소 밖 소비자도 없다(사용자 확인). 그래서 deprecated 단계 없이 바로 지운다(SPA의 `ListKind::Index { search }`도 함께 지운다).
- 검토한 대안: 같은 엔드포인트에서 `search`가 있으면 offset 응답을 내는 방식. 한 경로가 두 가지 응답 모양을 갖게 되고 swagger·계약 fixture도 둘로 갈라져서 택하지 않았다.

### 등록: SPA 폼 + JSON API (결정 2-가)
- `POST /api/v1/articles`를 새로 만들고, SPA 폼이 이를 부른다. 성공하거나 기존 기사로 보낼 때는 SPA 상세로 클라이언트 이동하면서 상단 알림을 띄운다. 실패하면 폼에 오류를 보인다.
- 검토한 대안: SPA가 폼만 그리고 Rails form POST·리다이렉트·flash를 그대로 쓰는 방식. 실패 시 Rails가 Phlex 폼을 다시 그려야 해서 "완전히 옮긴다"에 맞지 않아 택하지 않았다.

## 설계

### 1. 검색 API `GET /api/v1/articles/search`
- 인증 불필요. 파라미터: `q`(필수. 다듬은 뒤 비면 400 `parameter_missing`), `page`(1부터, 없으면 1). 검색어 정규화(공백 정리, 100자)는 지금 Rails와 같다. 정규화는 `ArticlesController`에서 함수로 옮겨 하나만 둔다.
- 후보와 순서는 `Articles::Search.index_html`을 그대로 쓴다(관련도 순, 같은 후보 수). 그래서 Rails 화면과 SPA의 결과가 같다는 것이 구조적으로 보장된다. 페이지 범위를 넘으면 빈 `articles`와 실제 `pages`를 돌려준다(`Pagy::RangeError`를 400/500으로 흘리지 않는다).
- 응답:
  ```json
  { "articles": [ArticleSerializer...], "count": 37, "page": 1, "pages": 3, "suggestions": ["…"] }
  ```
  - `articles`는 목록 API와 같은 `ArticleSerializer`(liked/boosted 포함)다.
  - `suggestions`는 결과가 없을 때만 비어 있지 않다(`IndexResult`의 불변식과 같다).
- 비로그인 응답에는 목록 API와 같은 캐시 정책을 쓴다.
- rswag 스펙, swagger, `web/contract/articles_search.json` fixture를 함께 만든다.

### 2. 검색 화면 (SPA)
- 라우트
  - `config/routes.rb`의 `search` 제약을 지워 `/articles`는 검색어가 있든 없든 셸이 응답하게 한다.
  - SPA의 `/articles` 라우트는 쿼리에 `search`가 있으면 검색 화면을, 없으면 지금 목록 화면을 그린다. `source=google`이면 Google 탭이다.
  - 헤더 검색 폼(`site_header.rs`, 지금은 일반 GET form)은 SPA 안에서 `/articles?search=…`로 클라이언트 이동하게 바꾼다. 같은 출처 링크라 라우터가 처리하는 방식과 맞춘다.
- Ruby-News 탭
  - `Views::Articles::Index`의 구성과 순서를 그대로 옮긴다: h1 → 탭 → 건수+검색어 → 모바일 태그 → (결과 없음+추천어 상자) → 카드 → 페이지 이동 / 데스크톱 사이드바.
  - 카드는 지금 SPA 목록 카드(`ArticleCard`)를 쓴다.
  - 사이드바는 지금 목록 화면처럼 `/api/v1/sidebar`를 쓴다.
  - 추천어는 `/articles?search=<추천어>` 링크다(`SearchSuggestion`과 같은 모양).
- 페이지 이동: Rails `Components::Pagination`과 같은 모양(이전·번호·다음, 현재 페이지 `aria-current`)의 SPA 컴포넌트를 만든다. 링크는 `?search=…&page=N`이고 `source`는 싣지 않는다. 다른 페이지로 가면 화면 위로 스크롤한다.
- Google 탭
  - 탭 링크는 `?search=…&source=google`이다.
  - CSE 스크립트 로더를 Rust로 옮긴다. 엔진 id `119e8b7b7b2f64488`, 스크립트는 한 번만 불러오고, 10초 타임아웃이 나면 오류 문구를 보인다. 탭을 벗어나면 정리한다.
  - CSE가 그린 결과는 Google 마크업이므로 SPA는 컨테이너만 제공한다.
  - 문구는 `articles.index.google.*`와 같은 내용을 `web/locales/{ko,ja}.json`에 둔다.
- meta: 셸과 meta API는 지금 Rails 검색 화면과 같은 제목(`articles.index.title`)을 낸다. noindex는 지금처럼 걸지 않는다. 검색어가 있는 셸 응답은 지금처럼 비로그인이면 `cacheable_page!`를 건다.
  - ItemList(Ruby-News 탭)는 **셸에서만** 낸다. 지금 Rails처럼 `page`를 반영해 그 페이지의 기사로 만든다. 셸은 검색을 한 번 돌린다.
  - meta API(클라이언트 이동용)는 검색을 돌리지 않고 제목·설명만 돌려준다. 크롤러는 셸을 받으므로 클라이언트 이동 중의 JSON-LD는 쓸모가 없고, 하이브리드 검색(임베딩·DB 질의)을 검색 API와 중복으로 돌리지 않기 위해서다. (설계 판단)

### 3. 등록 API `POST /api/v1/articles`
- 로그인 필수. CSRF는 기존 `Api::V1::BaseController` 규칙(실제 JSON 요청·Bearer만 면제)을 그대로 쓴다.
- 레이트리밋은 지금 `ArticlesController`와 같은 두 한도(회원 5/h, 전체 30/h, 같은 키·예외)를 옮긴다. 초과하면 429 `{ "error": "rate_limited", "message": "<posts.rate_limit_exceeded>" }`를 준다.
- 요청: `{ "article": { "url": "…" } }`
- 응답
  - `201 { "slug": "…", "status": "created" }`: 등록자가 좋아요하고 `ArticleJob`을 큐에 넣는다(지금과 같다).
  - `200 { "slug": "…", "status": "exists" }`: 살아 있는 기존 기사.
  - `422 { "error": "validation_failed", "messages": [...], "url_messages": [...] }`
    - `messages`는 base 오류와 url 필드 오류를 포함한 모든 full message다(폐기·부분 중복·충돌 문구 포함). `url_messages`는 url 필드 오류다.
    - 문구는 서버 로케일로 만든다(프로젝트 원칙: API 로케일은 서버가 고른다). 기존 댓글 API의 `validation_failed` 형식을 넓힌 것이다.
  - 분기 로직(`Articles::Submission` 결과 해석, 오류 치환)은 지금 컨트롤러의 것을 옮기고 HTML 컨트롤러에서는 지운다.

### 4. 등록 화면 (SPA)
- `/articles/new`를 셸이 응답한다. **비로그인 요청은 셸 단계에서 지금처럼 로그인 화면으로 리다이렉트한다.** SpaController가 이 페이지에만 인증을 요구한다. 폼이 깜빡 보이는 일이 없고 지금 동작과 같다.
- 화면은 `Views::Articles::New`의 구성과 순서를 그대로 옮긴다: 배지 → h1 → 부제 → 카드 안 폼(오류 상자, URL 필드와 필드 오류, 제출 버튼) → "목록으로" 링크.
  - 지금 화면의 원색 rgba 그라데이션(`bg-[radial-gradient(...rgba(16,185,129...))]`)은 시맨틱 토큰 규칙에 맞지 않는다. 같은 효과를 토큰으로 표현할 수 없으면 뺀다.
- 제출 중에는 버튼을 비활성화해 중복 제출을 막는다.
- 결과 처리
  - 201·200 → 상세로 클라이언트 이동, 상단 알림(`articles.create.success` / `already_exists`, notice)
  - 422 → 오류 상자와 필드 오류
  - 429 → 오류 상자에 한도 문구
  - 401(폼을 연 채 세션 만료) → 헤더와 같은 `login_redirect_url`(현재 경로를 return_to로)로 이동 (설계 판단)
  - 네트워크 오류 → 일반 오류 문구
- **상단 알림 확장**: 지금 `FlashMessages`는 셸 meta로만 메시지를 받는다. SPA 코드가 알림을 넣을 수 있게 컨텍스트 하나(메시지 목록 signal)를 연다. 이동 후 사라지는 규칙은 "알림을 넣은 뒤의 첫 화면에서는 유지하고, 그다음 이동에서 사라진다"로 한다. 등록 → 상세 이동 직후 알림이 바로 지워지면 안 되기 때문이다.

### 5. 삭제 (마지막 PR)
- 지울 것
  - Rails 액션: `ArticlesController#index`·`#new`·`#create`와 그 전용 private 메서드·상수·레이트리밋. `#show`(.md)는 남긴다.
  - 뷰: `Views::Articles::Index`, `Views::Articles::New`
  - 컴포넌트: `Components::Articles::SearchTabs`·`GoogleSearch`·`SearchSuggestion`·`Form`, `Components::StructuredData::ItemList`, `Components::RecentBlogPostsSidebar`
  - Stimulus: `google_search_controller.js`
  - 쓰지 않게 된 locale 키, 해당 테스트
- 남길 것: `Components::Pagination`·`Components::Articles::Article`(프로필 목록이 쓴다), `Components::TagsSidebar`(사이드바 API가 참조한다). 삭제 직전에 참조를 다시 확인한다.
- 라우트에서 `resources :articles`의 `index`·`new`·`create`를 지우면 `articles_path`·`new_article_path` 헬퍼가 사라진다. Phlex 레이아웃(헤더 검색 폼, 메뉴의 "기사 등록" 링크 등)이 쓰는 헬퍼는 문자열 경로나 남는 라우트 이름으로 바꾸고, 헬퍼 이름을 지켜야 하면 SPA 블록에서 `as:`로 정의한다.
- AGENTS.md SPA 절과 routes.rb 주석을 고친다. 검색 예외 문장을 지우고, 롤백은 PR revert라고 적는다.

### PR 나누기 (스택)
1. **검색·등록 API**: 두 엔드포인트, rswag/swagger, 계약 fixture, 목록 API의 `search` 제거(SPA `ListKind::Index { search }` 제거 포함). 화면 변화 없음.
2. **SPA 검색 화면**: 라우트 제약 제거, 검색·Google 탭·페이지 이동, 헤더 검색 클라이언트 이동, 셸 meta.
3. **SPA 등록 화면**: `/articles/new` 셸 전환(셸 인증), 폼, 상단 알림 확장.
4. **Phlex·Rails 삭제**: 위 5번. 이 단계부터 롤백은 PR revert다.

각 PR은 초록 상태를 유지한다. 2·3에서는 Rails 액션이 라우트에서만 빠지고 남아 있다가 4에서 지워진다(1·2단계와 같은 방식).

## 테스트·검증
- API: rswag 요청 스펙
  - 검색: 관련도 순서가 `Articles::Search.index_html`과 같은지, 페이지 경계·범위 밖 페이지, 빈 검색어 400, 결과 없음일 때만 추천어, 비로그인 liked/boosted 빈 값.
  - 등록: 각 분기, 비로그인 401, CSRF(폼 요청 거부), 레이트리밋 429.
- 계약: `SPA_CONTRACT_WRITE=1`로 fixture를 만들고 `web/tests/contract.rs`에서 역직렬화를 검사한다.
- SPA: Rust 단위 테스트(쿼리→화면 종류 판별, 페이지 번호 계산), wasm 테스트(검색 결과·추천어·페이지 이동 마크업, Google 탭 로딩/오류 문구, 등록 폼의 오류 표시와 제출 중 비활성, 알림 유지 규칙).
- 셸: 검색어가 있는 `/articles`와 `/articles/new`가 셸을 응답하는지, 비로그인 `/articles/new`가 로그인으로 리다이렉트하는지 controller 테스트로 확인한다.
- 브라우저: 개발 서버에서 Rails 화면과 SPA를 나란히 비교한다(헤딩 순서, 카드 수, 페이지 이동, 추천어, Google 탭). 기사 등록은 실제 LLM 작업을 큐에 넣으므로 브라우저에서는 검증 실패 경로만 확인한다.
- 완료 전: rspec → rails test → `bin/rake quality`, web은 `wasm-pack test --headless --chrome`.

## 빌더에게 맡기는 것
- 검색 응답 캐시 헤더의 정확한 값(목록 API의 기존 정책을 따른다).
- SPA 페이지 이동 컴포넌트에서 번호를 몇 개 보이고 생략 표시를 어떻게 할지(Rails `Components::Pagination`의 현재 동작을 따른다).
- 알림 컨텍스트의 구체적인 타입 이름과 모듈 위치.
- 검색어 정규화 함수의 이름과 위치(`app/functions/` 규칙).

## Decisions
- **기사 영역을 완전히 옮긴다.** — 사용자 요청: "article 과 관련 된 것들을 열심히 완전히 옮겨야 한다".
- **검색 결과는 관련도 순 + 페이지 번호(A).** — 지금 사용자가 보는 순서와 하이브리드 검색 튜닝(#1112)을 지키려고. 최신순 + 더 보기(B)는 작업이 적지만 검색 품질이 바뀐다.
- **목록 API의 `search`는 바로 지운다.** — 사용자: "바깥 소비자가 없다".
- **검색 API는 전용 엔드포인트(1-가).** — 목록 계약(keyset)과 검색 계약(offset)을 섞지 않으려고.
- **등록은 SPA 폼 + JSON API(2-가).** — Rails form POST를 쓰면 실패 시 Phlex 폼이 남아 목표와 맞지 않는다.
- **`/articles/:slug.md`는 Rails에 둔다.** (제안, 사용자가 이의를 제기하지 않음) — 화면이 아니라 응답이다.
- **Google 탭 유지, 스크립트 로더는 Rust로.** (제안) — 지금 기능을 줄이지 않으려고.
- **검색 페이지 이동 UI는 Rails `Components::Pagination` 모양.** (제안) — SPA는 기존 Phlex 구조를 따른다는 원칙에 맞추려고.
- **`/articles/new` 비로그인은 셸에서 리다이렉트.** (설계 판단) — 지금 동작과 같고, 폼이 깜빡 보이지 않는다.
- **스택 PR 4개(API → 검색 → 등록 → 삭제).** (제안) — 1·2단계와 같은 점진 전환.
