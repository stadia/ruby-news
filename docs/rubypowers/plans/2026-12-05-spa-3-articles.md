# SPA 3단계 — 기사 영역 마무리(검색·등록) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 검색어가 있는 `/articles`(두 탭)와 `/articles/new`를 SPA로 옮기고, 대체된 Phlex·Rails 기사 화면 코드를 지운다.

**Architecture:** 검색 전용 `GET /api/v1/articles/search`(관련도 순, offset 페이지)와 `POST /api/v1/articles`를 만든다. SPA `/articles`는 쿼리의 `search`로 목록과 검색 화면을 나누고, `/articles/new`는 셸이 로그인을 확인한 뒤 SPA 폼이 JSON API로 등록한다. PR 4개를 스택으로 쌓는다(API → 검색 → 등록 → 삭제).

**Tech Stack:** Rails 8.1, Alba, rswag, Minitest·RSpec, Sorbet(inline RBS), Pagy, Leptos 0.9 CSR, wasm-bindgen-test.

**Spec:** `docs/rubypowers/specs/2026-12-05-spa-3-articles-design.md` (승인됨). 기준 동작은 spec의 "지금의 동작" 절이다.

## Global Constraints

- **스택 PR**: PR1 `feat/spa-articles-api`(Task 1–2, base `main`) → PR2 `feat/spa-articles-search`(Task 3–5, base PR1) → PR3 `feat/spa-articles-new`(Task 6–7, base PR2) → PR4 `chore/remove-phlex-articles`(Task 8, base PR3). 각 PR은 초록 상태여야 한다. 앞 PR이 squash 머지되면 뒤 브랜치는 `git rebase --onto`로 옮긴다.
- 새 worktree는 `.env*`·`tmp/local_secret.txt`·`public/spa-assets`를 메인 체크아웃에서 복사한다. Ruby 명령은 `mise exec --`로 실행한다.
- 검색 후보와 순서는 `Articles::Search.index_html`(→ `Articles::Query.index_html` → `html_candidate_scope`)을 그대로 쓴다. 후보 수 계산(`Pagy::DEFAULT[:items] || 10` × `PAGE_FACTOR`)과 페이지당 건수(`Pagy::OPTIONS[:limit]` = 15)를 바꾸지 않는다. *(이력 문서: 후보 수 50건 제한은 `#1355`로 대체됨)*
- 검색어 정규화: `strip` 후 100자(`SEARCH_TERM_MAX_LENGTH`)로 자르고, 비면 nil. Rails와 API가 같은 함수를 쓴다.
- Google CSE 엔진 id는 `119e8b7b7b2f64488`, 스크립트 URL은 `https://cse.google.com/cse.js?cx=<engine>`, 로드 타임아웃은 10초.
- 등록 레이트리밋: 회원별 시간당 5건, 전체 시간당 30건(`GLOBAL_CREATE_LIMIT`), `rate_limit_key`·`rate_limit_exempt?`(관리자 면제)는 `RateLimiting` concern 것을 쓴다.
- API 쓰기는 `Api::V1::BaseController`의 CSRF 규칙(실제 JSON 요청·Bearer만 면제)을 그대로 쓴다. 면제를 넓히지 않는다.
- 오류 응답 문구는 서버 로케일로 만든다(SPA는 받은 문구를 텍스트로만 그린다).
- 함수 모듈은 `app/functions/`, `class << self`, 도메인 이름 진입점(`call` 금지). 값 묶음은 `Data.define`(심볼만), 멤버 타입은 `sorbet/rbi/shims/data_definitions.rbi`. 소스에 `T.must`/`T.let` 금지.
- SPA는 기존 Phlex 화면의 구성·순서를 따른다. 시맨틱 토큰만, Tailwind v4 명칭, 터치 영역 44px, `bg-surface-muted` 위 `text-content-muted` 금지. SPA 문구는 `web/locales/{ko,ja}.json`에 Rails locale과 같은 값으로 둔다.
- API 모양을 바꾸는 커밋은 `RAILS_ENV=test bundle exec rails rswag:specs:swaggerize`와 `SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb`를 같이 돌린다. id·blob 서명만 바뀐 fixture diff는 되돌린다.
- web/ 변경: `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `cd web && wasm-pack test --headless --chrome`. 완료 전 `bundle exec rspec` → `bin/rails test` → `bin/rake quality`를 돌려 수치를 기록한다. `srb tc`, `rubocop`, `bin/packwerk check`도 통과해야 한다.
- Rails 화면 코드(`ArticlesController#index/new/create`, `Views::Articles::Index/New`, 관련 컴포넌트)는 Task 8 전까지 지우지 않는다. 라우트에서만 빠진다.

## Review Focus

1. **범위 밖 페이지·이상한 page 값**(`page=999`, `page=0`, `page=abc`): 400/500이 아니라 빈 `articles`와 실제 `pages`(0·음수·문자는 1페이지) → Task 1 테스트.
2. **검색어가 공백뿐이거나 100자를 넘는 경우**: 공백뿐이면 API 400, 셸은 일반 목록. 100자 초과는 잘라서 검색 → Task 1·3 테스트.
3. **로그인 사용자의 검색 셸**: 공개 캐시되면 안 된다(`Cache-Control`에 `public` 없음). 비로그인은 `public, max-age=300` → Task 3 테스트.
4. **등록 직후 상세 이동**: 알림이 상세 화면에서 바로 지워지면 안 되고, 그다음 이동에서 사라져야 한다 → Task 7 테스트.
5. **같은 페이지 링크를 다시 누르거나 검색어만 바꿔 이동**: 이전 검색 결과가 남지 않고 새 쿼리로 다시 읽는다(목록 `For` 키 방식과 같게) → Task 4 테스트.

---

## PR1: API (`feat/spa-articles-api`)

### Task 1: 검색 API `GET /api/v1/articles/search`와 목록 API의 `search` 제거

**Files:**
- Create: `app/functions/articles/search_term.rb`
- Modify: `app/controllers/api/v1/articles_controller.rb`, `app/controllers/articles_controller.rb`(정규화 함수 사용), `app/functions/articles/query.rb`(`index_json`의 search 분기, `json_candidate_scope`, `JSON_SEARCH_LIMIT` 제거), `config/routes.rb`(api `articles` collection에 `get :search`)
- Modify: `web/src/types.rs`(`SearchPage`), `web/src/pages/article_list.rs`·`articles_index.rs`(`ListSource::Index`에서 `search` 제거), `web/tests/contract.rs`
- Test: `spec/requests/api/v1/articles_spec.rb`, `spec/requests/spa_contract_fixtures_spec.rb`, `test/functions/articles/search_term_test.rb`
- Generated: `swagger/v1/swagger.yaml`, `web/contract/articles_search.json`

**Interfaces:**
- Produces: `Articles::SearchTerm.normalize(raw) #: (untyped) -> String?`, `Articles::SearchTerm::MAX_LENGTH = 100`
- Produces: `GET /api/v1/articles/search?q=&page=` → `{ articles: [ArticleSerializer], count: Integer, page: Integer, pages: Integer, suggestions: [String] }`
- Produces (Rust): `types::SearchPage { articles: Vec<Article>, count: u32, page: u32, pages: u32, suggestions: Vec<String> }`, `ListSource::Index`(필드 없음)

- [ ] **Step 1: 실패하는 테스트 작성**
  - `search_term_test.rb`: `normalize("  ruby  ") == "ruby"`, `normalize("   ")`·`normalize(nil)`은 nil, 101자 입력은 100자.
  - rswag `path '/api/v1/articles/search'`: 200 스키마(위 Produces 모양, `required` 전부). 400 `q` 없음·공백뿐(`{ error: "parameter_missing", parameter: "q" }`).
  - 추가 케이스(`describe '검색 API 추가 케이스'`):
    - 순서: `Articles::HybridSearch.run`을 stub으로 `[c, a, b]` id를 돌려주게 하면 응답 slug 순서가 c, a, b다.
    - 페이지: 후보 20개면 `page=2`에 5건, `pages: 2`. `page=999`는 빈 `articles`와 `pages: 2`. `page=0`·`page=abc`는 1페이지.
    - `suggestions`: 결과가 있으면 `[]`. 결과가 없으면 `Articles::Search.suggest` stub 값.
    - 비로그인 `liked`/`boosted`는 false.
  - 목록 API: `GET /api/v1/articles?search=ruby` 응답이 `search` 없는 응답과 같다(파라미터 무시).
- [ ] **Step 2: 실행해 실패 확인** — `mise exec -- bundle exec rspec spec/requests/api/v1/articles_spec.rb`, `mise exec -- bin/rails test test/functions/articles/search_term_test.rb`
- [ ] **Step 3: 구현**
  - `Articles::SearchTerm.normalize`: `ArticlesController#normalized_search_term`이 이를 쓰게 바꾼다(`SEARCH_TERM_MAX_LENGTH` 상수는 이 모듈의 `MAX_LENGTH`로 옮긴다).
  - `Api::V1::ArticlesController#search`: 인증을 건너뛰는 목록에 추가한다. 정규화한 `q`가 nil이면 `ActionController::ParameterMissing.new(:q)`를 올린다. `Articles::Search.index_html(search:, pagy: ->(rel) { pagy(:offset, rel) })`(Pagy가 `params[:page]`를 읽는다). Pagy 43.8.9는 `raise_range_error`가 꺼져 있으면 범위 밖 페이지에 빈 결과를 준다. 이 기본값에 기대고 예외를 잡는 코드를 넣지 않는다. 응답의 `page`는 `pagy.page`, `pages`는 `pagy.pages`, `count`는 `pagy.count`다. *(이력 문서: `pagy:` 람다는 `#1359`에서 `Articles::Search.index_html(search:, page:)`의 단일 쿼리 윈도 집계로 대체됨)*
  - 목록 API의 캐시 정책을 검색에도 같게 적용한다(목록 API에 정책이 없으면 붙이지 않는다).
  - `index`는 `Articles::Query.index_json`(인자 없음)만 쓴다.
- [ ] **Step 4: swagger·fixture·Rust 타입**
  - `swaggerize` 실행.
  - 계약 fixture spec에 `capture 'articles_search', '/api/v1/articles/search?q=Ruby', operation: '/api/v1/articles/search'`. `HybridSearch`를 stub으로 고정해 결과가 1건 이상 나오게 한다(그래야 `suggestions`가 항상 `[]`로 모양이 안정된다).
  - `SPA_CONTRACT_WRITE=1`로 기록. `web/tests/contract.rs`에 `articles_search.json` → `SearchPage` 역직렬화 테스트.
  - `ListSource::Index { search }` → `ListSource::Index`. `count_text`의 search 인자와 테스트는 Task 4가 검색 화면에서 쓰므로 남긴다.
- [ ] **Step 5: 통과 확인** — 위 rspec·minitest, `cargo test`, `wasm-pack test`, `srb tc`, `rubocop`
- [ ] **Step 6: 커밋** — `feat(api): 검색 전용 API를 만들고 목록 API의 search를 없앤다`

### Task 2: 등록 API `POST /api/v1/articles`

**Files:**
- Modify: `app/controllers/api/v1/articles_controller.rb`, `config/routes.rb`(api `resources :articles, only: %i[index show create]`)
- Test: `spec/requests/api/v1/articles_spec.rb`
- Generated: `swagger/v1/swagger.yaml`

**Interfaces:**
- Produces: `POST /api/v1/articles` body `{ article: { url } }`
  - `201 { slug, status: "created" }`
  - `200 { slug, status: "exists" }`
  - `422 { error: "validation_failed", messages: [String], url_messages: [String] }` — `messages`는 Rails 폼 오류 상자처럼 **모든** full message, `url_messages`는 url 필드 메시지(`errors[:url]`).
  - `429 { error: "rate_limited", message: String }`
  - `401`(비로그인, 기존 Devise JSON)

- [ ] **Step 1: 실패하는 테스트 작성** (rswag `post` + 추가 케이스)
  - 201: `Articles::Submission.save_submitted` stub `:created` → 응답 slug, 등록자가 좋아요했고 `ArticleJob`이 enqueue됐다(`have_enqueued_job(ArticleJob).with(article.id)`).
  - 200: `:duplicate`이고 기존 기사가 살아 있으면 그 slug와 `exists`.
  - 422 각 분기: `:duplicate` + 폐기 기존 기사 → `messages`에 `discarded_url` 문구. `:duplicate` + 기존 기사 없음 → `submit_conflict`. `:discarded` → `discarded_url`. `:invalid` + `origin_url` taken → `partial_duplicate`(그리고 `origin_url` 항목명이 문구에 없다). url 빈 값 → `url_messages`가 비어 있지 않다.
  - 401: 비로그인.
  - CSRF: `ActionController::Base.allow_forgery_protection = true`인 상태에서 폼 인코딩(`application/x-www-form-urlencoded`) POST는 거부되고, JSON POST는 통과한다(기존 `cookie_session_spec.rb`의 방식을 따른다).
  - 429: 같은 회원이 6번째 요청에서 429와 `rate_limited`. 관리자는 면제. 레이트리밋 테스트는 메모리 캐시 스토어로 격리한다(기존 `ArticlesController` 레이트리밋 테스트가 쓰는 방법을 찾아 따른다).
- [ ] **Step 2: 실행해 실패 확인**
- [ ] **Step 3: 구현**
  - `ArticlesController#create`와 `respond_with_existing_article`의 분기·오류 치환을 API 컨트롤러로 옮긴다(HTML 쪽은 Task 8에서 지운다. 그때까지 두 곳에 같은 분기가 있다).
  - `include RateLimiting`, 두 `rate_limit` 선언(`only: :create`). `with:`는 429 JSON을 내는 private 메서드로, 문구는 `I18n.t("posts.rate_limit_exceeded")`. HTML 컨트롤러와 카운터를 공유하게 할 수 있으면(Rails `rate_limit`의 `scope:` 지원 여부 확인) 같은 scope를 준다. 없으면 그대로 두고 커밋 메시지에 "전환 기간에는 카운터가 컨트롤러별"이라고 적는다.
  - `article_params`는 `params.expect(article: [:url])`다. `article`이 없거나 객체가 아니면 `ParameterMissing` 400이다(`require(...).permit`은 `article: "x"`에서 500). url은 `.to_s.strip`으로 읽어 문자열이 아닌 값도 모델 검증 422로 보낸다.
- [ ] **Step 4: swaggerize 후 통과 확인** — rspec, `srb tc`, `rubocop`, `bin/packwerk check`
- [ ] **Step 5: 커밋** — `feat(api): 기사 등록 API를 만든다`
- [ ] **Step 6 (PR1 마무리)**: 전체 rspec → rails test → quality, push, PR 생성(본문에 수치·스택 위치).

## PR2: 검색 화면 (`feat/spa-articles-search`, base PR1)

### Task 3: 검색 셸 라우팅·meta·캐시

**Files:**
- Modify: `config/routes.rb`(SPA 블록의 `search` 제약 제거, 주석 갱신), `app/controllers/spa_controller.rb`, `app/controllers/concerns/spa_meta.rb`
- Test: `test/controllers/spa_controller_test.rb`, `spec/requests/api/v1/meta_spec.rb`

**Interfaces:**
- Consumes: `Articles::SearchTerm.normalize`, `Articles::Search.index_html`
- Produces: `spa_meta_for(path, search: nil, page: nil)` — 셸만 `search`·`page`를 넘긴다. meta API는 넘기지 않는다.

- [ ] **Step 1: 실패하는 테스트 작성**
  - `GET /articles?search=ruby`는 SPA 셸(200, `<!--HEAD-->`가 치환됨)이고 title은 `I18n.t("articles.index.title")`.
  - Ruby-News 탭 셸에는 `ItemList` JSON-LD가 있고 `name`은 `articles.index.item_list_name`, URL은 그 페이지 검색 결과다(`HybridSearch` stub, `page=2`면 2페이지 기사).
  - `source=google` 셸에는 ItemList가 없다. 결과가 0건이어도 ItemList가 없다.
  - 비로그인 검색 셸은 `Cache-Control: public, max-age=300`, 로그인은 `public` 없음. 검색어 없는 `/articles` 셸은 지금처럼 캐시하지 않는다.
  - `GET /articles?search=%20%20`은 일반 목록 셸(ItemList 없음).
  - meta API `?path=/articles`는 검색어와 관계없이 제목만 돌려주고 검색을 돌리지 않는다(`Articles::HybridSearch`가 호출되지 않음 단언).
- [ ] **Step 2: 실행해 실패 확인**
- [ ] **Step 3: 구현**
  - routes: `constraints(... search.blank? ...)` 블록을 풀어 `get "articles", to: "spa#show", ... spa_page: "index"`만 남긴다.
  - `SpaController#show`: `search = Articles::SearchTerm.normalize(params[:search])`. `spa_meta_for(request.path, search:, page: params[:page])`. 캐시 조건은 `home` 또는 (`index`이고 `search` 있음), 그리고 flash 없음.
  - `SpaMeta`: `index` 분기에서 `search`가 있고 `params[:source] != "google"`이면 검색을 한 번 돌려 `extra_json_ld`에 `Articles::ItemListSchema.payload(name: t("articles.index.item_list_name"), urls:)`를 넣는다(결과 0건이면 넣지 않음). 페이지는 `pagy(:offset, rel, page:)`. 범위 밖 페이지는 ItemList 없음. *(이력 문서: `#1359`에서 `Articles::Search.page_articles(search:, page:)`로 대체됨)*
- [ ] **Step 4: 통과 확인** — `bin/rails test test/controllers/spa_controller_test.rb`, meta rspec, `srb tc`
- [ ] **Step 5: 커밋** — `feat(spa): 검색어가 있는 /articles도 SPA 셸이 응답한다`

### Task 4: SPA 검색 화면(Ruby-News 탭)·페이지 이동·헤더 검색

**Files:**
- Create: `web/src/pages/article_search.rs`, `web/src/components/pagination.rs`, `web/src/components/search_tabs.rs`
- Modify: `web/src/pages/articles_index.rs`, `web/src/pages/mod.rs`, `web/src/components/mod.rs`, `web/src/components/site_header.rs`(`SearchForm`), `web/locales/{ko,ja}.json`
- Test: `web/tests/web.rs`, 각 파일의 `#[cfg(test)]`

**Interfaces:**
- Consumes: `types::SearchPage`, `api::get`, `/sidebar`, `ArticleCard`, `TagsSidebar`·`RecentBlogPostsSidebar`, `count_text`
- Produces:
  - `pub enum SearchSource { RubyNews, Google }`, `pub fn SearchSource::from_query(source: Option<&str>) -> SearchSource`(`"google"`만 Google)
  - `pub fn search_path(q: &str, page: u32) -> String` → `/articles/search?q=<enc>&page=<n>`(API 경로)
  - `pub fn page_window(current: u32, last: u32) -> (u32, u32)` — Rails `Components::Pagination#page_window`와 같은 결과(현재−1부터 3칸, 끝에 닿으면 앞으로 민다)
  - `pub fn page_href(search: &str, page: u32) -> String` → `/articles?search=<enc>&page=<n>`(화면 링크, `source` 없음)
  - `#[component] Pagination(search: String, page: u32, pages: u32)`, `#[component] SearchTabs(search: String, source: SearchSource)`, `#[component] ArticleSearch(search: String, source: SearchSource, page: u32)`

- [ ] **Step 1: 실패하는 테스트 작성**
  - 단위: `page_window(1, 10) == (1, 3)`, `(5, 10) == (4, 6)`, `(10, 10) == (8, 10)`, `(1, 2) == (1, 2)`. `SearchSource::from_query(Some("google")) == Google`, `None`·`Some("x")`는 RubyNews. `search_path("루비 3", 2)`가 퍼센트 인코딩된다.
  - wasm(`web/tests/web.rs`, `ArticleSearch`를 Router 안에서 렌더하고 API 응답은 기존 테스트의 mock 방식을 따른다):
    - 구성 순서: h1(`articles.index.heading`) → 탭(`role=tablist`, Ruby-News 탭 `aria-current="page"`) → 건수+검색어 → 카드 목록.
    - 결과 0건 + 추천어 2개 → 안내 문구와 `/articles?search=<추천어>` 링크 2개.
    - `pages: 3, page: 2` → 이전·1·2·3·다음 링크, 2에 `aria-current="page"`. `pages: 1`이면 페이지 이동 없음.
    - 검색어를 바꿔 이동하면(라우터 navigate) 새 검색어로 다시 요청한다(이전 결과가 남지 않음).
  - wasm: 헤더 검색 폼 제출이 전체 페이지 이동 없이 `/articles?search=…`로 라우팅된다.
- [ ] **Step 2: 실행해 실패 확인** — `cargo test`, `wasm-pack test --headless --chrome`
- [ ] **Step 3: 구현**
  - `ArticlesIndex`: `use_query_map`의 `search`를 정규화(trim, 100자, 비면 None). 있으면 `ArticleSearch`, 없으면 지금 `ArticleList`. `page`는 1 이상의 정수, 아니면 1.
  - `ArticleSearch`의 마크업과 클래스는 `Views::Articles::Index#render_ruby_news_results`와 `Components::Articles::SearchTabs`·`SearchSuggestion`·`Components::Pagination`(RubyUI Pagination 클래스 포함)을 그대로 옮긴다. 사이드바 데이터는 `ArticleList`처럼 `/sidebar`에서 읽는다.
  - `(search, source, page)`를 키로 결과 Resource를 다시 만든다(`ArticleList`의 `<For each=[key]>` 방식).
  - 페이지 이동 후 화면 위로 스크롤한다(`window.scroll_to_with_x_and_y(0.0, 0.0)`).
  - `SearchForm`은 `leptos_router::components::Form`(method GET, action `/articles`)으로 바꾸고, 위의 "브라우저가 직접 이동한다" 주석을 고친다.
  - locale: `articles.index.tabs.ruby_news`·`tabs.google`·`search_source`·`no_results`·`try_searching` 값을 Rails ko/ja와 같게 넣는다.
- [ ] **Step 4: 통과 확인** — fmt·clippy·cargo test·wasm
- [ ] **Step 5: 커밋** — `feat(spa): 검색 결과를 관련도 순 페이지로 그린다`

### Task 5: Google 탭

**Files:**
- Create: `web/src/components/google_search.rs`
- Modify: `web/src/pages/article_search.rs`, `web/src/components/mod.rs`, `web/locales/{ko,ja}.json`, 필요하면 `web/Cargo.toml`의 `web-sys` features
- Test: `web/tests/web.rs`

**Interfaces:**
- Consumes: `SearchSource::Google`, `SearchTabs`
- Produces: `#[component] GoogleSearch(query: String, #[prop(default = 10_000)] timeout_ms: u32)`, `pub const ENGINE_ID: &str = "119e8b7b7b2f64488"`

- [ ] **Step 1: 실패하는 테스트 작성** (wasm)
  - `source=google`이면 설명(`articles.index.google.description`)과 로딩 문구가 보이고 오류 문구는 숨겨져 있다. Ruby-News 결과 API는 호출하지 않는다.
  - `timeout_ms=10`이고 스크립트가 뜨지 않으면(테스트에서 `window.google`이 없음) 오류 문구가 보이고 로딩 문구가 사라진다.
  - `head`에 `script#google-programmable-search-script`가 한 번만 생긴다(두 번 렌더해도 하나).
- [ ] **Step 2: 실행해 실패 확인**
- [ ] **Step 3: 구현** — `google_search_controller.js`의 동작을 옮긴다.
  - 전역 `window.__gcse = { parsetags: "explicit", callback }`
  - 스크립트 id `google-programmable-search-script`, 이미 로드됐으면(`window.google.search.cse.element`) 바로 렌더
  - `gname` 접두어 `ruby-news-programming-search`
  - `element.render({ div, tag: "searchresults-only", gname }, …)`처럼 JS가 하던 렌더 호출과 검색어 실행
  - 실패하면 스크립트를 지워 재시도할 수 있게 한다
  - 언마운트(`on_cleanup`)에서 타임아웃을 해제하고 CSE 요소를 정리한다
  - JS 객체 접근은 `js_sys::Reflect`를 쓴다. 정확한 렌더 인자는 원본 JS를 읽어 그대로 옮긴다.
- [ ] **Step 4: 통과 확인**
- [ ] **Step 5: 커밋** — `feat(spa): 검색 Google 탭을 옮긴다`
- [ ] **Step 6 (PR2 마무리)**: 개발 서버에서 Rails(:3000, main)와 SPA를 나란히 비교한다(헤딩 순서, 카드 수, 페이지 이동, 추천어, Google 탭 로드). 전체 테스트·quality, push, PR.

## PR3: 등록 화면 (`feat/spa-articles-new`, base PR2)

### Task 6: `/articles/new` 셸 전환과 셸 인증

**Files:**
- Modify: `config/routes.rb`(SPA 블록 `get "articles/new", to: "spa#show", format: false, defaults: { spa_page: "new" }, as: nil`), `app/controllers/spa_controller.rb`, `app/controllers/concerns/spa_meta.rb`, `web/src/app.rs`(`is_spa_path`에서 `new` 허용, `/articles/new` Route)
- Test: `test/controllers/spa_controller_test.rb`, `web/src/app.rs` 단위 테스트

**Interfaces:**
- Produces: `spa_page: "new"` → `spa_listing_meta(t("articles.new.title"))`. SPA Route `/articles/new`는 Task 7에서 `ArticleNew`에 연결한다(Task 6과 7은 같은 PR이라 중간 상태가 배포되지 않는다).

- [ ] **Step 1: 실패하는 테스트 작성**
  - 로그인 `GET /articles/new` → 셸 200, title `articles.new.title`, 공개 캐시 없음.
  - 비로그인 → 로그인 화면으로 302(지금 `authenticate_user!`와 같은 위치, 로그인 후 `/articles/new`로 돌아오는 Devise 저장 경로 포함).
  - meta API `?path=/articles/new` → 제목(비로그인이어도 200, 사용자 정보 없음).
  - `is_spa_path("/articles/new") == true`, `is_spa_path("/articles/new.md")`는 false 유지.
- [ ] **Step 2: 실행해 실패 확인**
- [ ] **Step 3: 구현** — `SpaController`에 `before_action :authenticate_user!, if: -> { params[:spa_page] == "new" }`(기존 `skip_before_action` 뒤). routes의 기존 `get "articles/new", to: "articles#new"` 줄을 셸로 바꾼다.
- [ ] **Step 4: 통과 확인**
- [ ] **Step 5: 커밋** — `feat(spa): /articles/new를 SPA 셸이 응답하고 비로그인은 로그인으로 보낸다`

### Task 7: SPA 등록 폼과 앱 알림

**Files:**
- Create: `web/src/pages/article_new.rs`
- Modify: `web/src/components/flash_messages.rs`, `web/src/api.rs`(`ApiError::Invalid`), `web/src/types.rs`(`SubmittedArticle`), `web/src/app.rs`(Route), `web/src/pages/mod.rs`, `web/locales/{ko,ja}.json`
- Test: `web/tests/web.rs`, 단위 테스트

**Interfaces:**
- Consumes: `POST /api/v1/articles`(Task 2), `api::send_json`, `api::article_path`, `api::login_redirect_url`
- Produces:
  - `ApiError::Invalid { messages: Vec<String>, url_messages: Vec<String> }`: 422 응답 본문이 `error == "validation_failed"`일 때. `url_messages`는 없으면 빈 Vec. 기존 `Status(422, Some(code))` 해석은 다른 코드에 그대로 둔다.
  - `types::SubmittedArticle { slug: String, status: String }`
  - `flash_messages::Flash` 컨텍스트: `pub fn push(&self, kind: &str, message: String)`. `FlashMessages`가 `provide_context`한다. 규칙: push한 메시지는 push 뒤 첫 경로·쿼리 변경에서는 남고, 그다음 변경에서 사라진다. 셸 meta 메시지는 지금처럼 첫 변경에서 사라진다.
  - `#[component] ArticleNew()`

- [ ] **Step 1: 실패하는 테스트 작성**
  - 단위: `ApiError::from_response(422, r#"{"error":"validation_failed","messages":["a"],"url_messages":["b"]}"#)` → `Invalid { messages: ["a"], url_messages: ["b"] }`. `url_messages` 없는 본문도 해석된다. `422 {"error":"invalid_parent"}`는 지금처럼 `Status(422, Some("invalid_parent"))`.
  - wasm `FlashMessages`: `push` 후 navigate 1번 → 알림이 있다. 한 번 더 navigate → 없다. meta 메시지는 navigate 1번에 사라진다(기존 테스트 유지).
  - wasm `ArticleNew`(API mock):
    - 구성 순서: 배지(`articles.new.badge`) → h1 → 부제 → 폼(URL 라벨·입력·제출) → 목록 링크(`/articles`).
    - 422 → 오류 상자 제목(`articles.form.errors_heading`, count 반영)과 `messages` 목록, 입력 아래 `url_messages`, 입력에 오류 테두리 클래스.
    - 429 → 오류 상자에 응답 `message`.
    - 제출 중 버튼 `disabled`.
    - 201 → `/articles/<slug>`로 이동하고 알림 `articles.create.success`가 보인다. 200(`exists`) → 알림 `articles.create.already_exists`.
    - 401 → `login_redirect_url`(return_to `/articles/new`)로 이동을 시도한다(테스트에서는 이동 URL 계산 함수를 단위 테스트로 확인해도 된다).
- [ ] **Step 2: 실행해 실패 확인**
- [ ] **Step 3: 구현**
  - 마크업은 `Views::Articles::New`·`Components::Articles::Form`의 구성·클래스를 옮긴다. 원색 rgba 그라데이션 div는 시맨틱 토큰으로 같은 표현을 할 수 없으면 뺀다(커밋 메시지에 기록).
  - 문구 키: `articles.new.{title,badge,heading,subtitle,back_to_list}`, `articles.form.{submit,errors_heading}`, `articles.create.{success,already_exists}`, `error.generic`(네트워크·기타). ko/ja 값은 Rails locale과 같게. `errors_heading`의 count 처리는 기존 `i18n.t_with` 방식을 따른다.
  - URL 라벨은 Rails `Article.human_attribute_name(:url)`의 ko/ja 값.
- [ ] **Step 4: 통과 확인** — fmt·clippy·cargo test·wasm
- [ ] **Step 5: 커밋** — `feat(spa): 기사 등록 화면을 SPA로 옮긴다`
- [ ] **Step 6 (PR3 마무리)**: 브라우저에서 등록 실패 경로(빈 URL, 이미 폐기된 URL)만 확인한다. 성공 경로는 LLM 작업을 큐에 넣으므로 확인하지 않는다. 전체 테스트·quality, push, PR.

## PR4: 삭제 (`chore/remove-phlex-articles`, base PR3)

### Task 8: 대체된 Rails·Phlex 기사 화면 삭제

**Files:**
- Delete: `app/views/articles/index.rb`, `app/views/articles/new.rb`, `app/components/articles/{search_tabs,google_search,search_suggestion,form}.rb`, `app/components/structured_data/item_list.rb`, `app/components/recent_blog_posts_sidebar.rb`, `app/javascript/controllers/google_search_controller.js`(그리고 controllers index에 등록돼 있다면 그 줄)
- Modify: `app/controllers/articles_controller.rb`(`index`·`new`·`create`와 그 전용 private·상수·`RateLimiting`·`Pagy::Method` 제거, `show`만 남김), `config/routes.rb`, `config/locales/{ko,ja,en}.yml`, `AGENTS.md`(SPA 절), `test/controllers/articles_controller_test.rb`·`articles_controller_html_test.rb`, `sorbet/rbi/dsl/*`(해당 컴포넌트만 재생성)

**Interfaces:**
- 경로 헬퍼 유지: `articles_path`(Phlex 내비, 사이트맵, 검색 폼)와 `new_article_path`(Phlex 내비, `/api/v1/account` 응답)를 계속 쓸 수 있어야 한다. SPA 블록의 `get "articles"`에 `as: :articles`, `get "articles/new"`에 `as: :new_article`을 주고 `resources :articles`의 `only:`에서 `index new create`를 뺀다. `article_path(slug)`는 `show`가 남아 그대로다.

- [ ] **Step 1: 삭제 전 참조 재확인** — 위 각 상수를 `grep -rn`으로 app·test·spec·config에서 찾아 삭제 목록 밖의 참조가 없음을 확인한다. `Components::Pagination`·`Components::Articles::Article`·`Components::TagsSidebar`는 남긴다. `Components::RecentBlogPostsSidebar`·`StructuredData::ItemList`에 다른 참조가 있으면 삭제 목록에서 뺀다.
- [ ] **Step 2: 테스트 정리** — Rails 검색·등록 화면만 검증하던 테스트를 지운다(API·SPA 테스트가 대체한다). `.md` 응답 테스트와 레이트리밋 외 공용 테스트는 남긴다. `articles_path`·`new_article_path`가 셸 경로를 가리키는지 단언을 하나 추가한다(`assert_equal "/articles", articles_path` 등).
- [ ] **Step 3: 삭제와 라우트 변경**, 쓰지 않게 된 locale 키 제거(`articles.index.google.*`·`tabs`·`try_searching` 등. SpaMeta가 쓰는 `articles.index.title`·`item_list_name`, `articles.new.title`은 남긴다). `bin/tapioca dsl`은 RUBYOPT 우회 패치로 돌리고 관계없는 RBI drift는 되돌린다.
- [ ] **Step 4: 문서** — AGENTS.md SPA 절: 검색어 있는 `/articles`·`/articles/new` Rails 예외 문장을 지우고, Rails에 남는 것은 `/articles/:slug.md`뿐이라고 적고, 롤백은 PR revert(#PR1~#PR4)라고 적는다. routes.rb SPA 블록 주석도 같이 고친다.
- [ ] **Step 5: 확인** — `srb tc`, `rubocop`, `packwerk check`, rspec → rails test → quality
- [ ] **Step 6: 커밋·PR** — `chore(articles): SPA로 대체된 Rails 검색·등록 화면을 지운다`
