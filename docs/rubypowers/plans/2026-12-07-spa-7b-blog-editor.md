# SPA 7단계 B — 블로그 편집기 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `/blog_posts/new`·`/blog_posts/:id/edit`(블로그 편집기)를 SPA 화면으로 옮기고, 편집 API를 `/api/v1`에 두고, Rails 편집기(`BlogPostsController` HTML·`Views::BlogPosts::Edit`·`Components::Posts::BlogEditor`·`blog_autosave` Stimulus)를 지운다.

**Architecture:** `web/`은 독립 프로젝트이고 Rails가 아닌 백엔드에도 붙어야 한다(사용자 결정 2026-12-07). 그래서 lexxy는 Rails 자산(importmap·젬)이 아니라 `web/`이 npm 패키지 `@37signals/lexxy`로 받아 SPA 빌드에 넣는다. 편집 경로는 일반 로그인 전용 SPA 셸이고 Rails는 접근 제한만 한다. 편집기 화면이 처음 그려질 때 lexxy 번들을 동적 import로 불러오므로 다른 화면에는 비용이 없고, 편집기 진입도 SPA 안쪽 이동이다. Leptos가 `<lexxy-editor>`를 그리고 값·이벤트로 연결하며, 자동저장 상태 기계는 순수 Rust로 두어 호스트에서 단위 테스트한다.

**Tech Stack:** Rails 8.1, Alba, rswag, Minitest/RSpec, npm `@37signals/lexxy`(esbuild로 단일 파일 번들), Leptos 0.9-rc1 CSR, gloo-net, wasm-bindgen-test.

**Spec:** `docs/rubypowers/specs/2026-12-06-spa-7-blog-management-design.md` (이 계획은 PR B 범위, PR A는 #1284로 머지됨)

## Global Constraints

- **이미지 업로드는 당분간 지원하지 않는다(사용자 결정 2026-12-07).** 단, 기존 글 본문의 이미지(`action-text-attachment`)는 편집·저장 후에도 그대로 남아야 한다. 그래서 lexxy `attachments`는 끄지 않고(끄면 lexxy가 첨부 태그를 허용하지 않아 기존 이미지가 사라진다), `lexxy:file-accept` 이벤트를 `preventDefault()`해 새 파일(붙여넣기·끌어놓기·선택)을 모두 거부하고, 툴바의 파일 업로드 버튼은 CSS로 숨긴다. 업로드 URL·CSRF meta·ActiveStorage는 싣지 않는다.
- 글쓰기 경험은 업로드를 뺀 나머지가 지금과 같다: lexxy 툴바 서식, 30초 주기 자동저장(변경이 있을 때만), 미리보기·발행. 반목표: 기존 글 본문(HTML)이 편집·저장으로 달라지는 것, 늦게 도착한 자동저장이 미리보기·발행 내용을 덮는 것, Turbo·Stimulus가 SPA 셸에서 부팅되는 것.
- 편집기 화면 마크업·클래스는 `app/views/blog_posts/edit.rb`·`app/components/posts/blog_editor.rb`와 같다(컨테이너 `max-w-4xl mx-auto py-8 px-4 sm:px-6 space-y-6`, 피드로 돌아가기 링크, `h1.sr-only`, 상태 문구, 미리보기(secondary)·발행 버튼, 제목 입력, `<lexxy-editor>` 클래스 `post-composer-editor lexxy-content w-full min-h-[520px] text-content` + `toolbar placeholder autocomplete="off"`, 하단 태그·상태, 오류 요약 박스). `name`/form/hidden `_method`는 없다.
- `<lexxy-editor>`에는 `data-direct-upload-url`·`data-blob-url-template`를 넣지 않는다. 초기 본문은 요소를 만들 때 `value` 속성으로 넣는다(lexxy가 연결 시 읽는다). 값 읽기는 요소의 `value` 프로퍼티, 변경 감지는 `lexxy:change`·`input`.
- 자동저장: 30초 주기, dirty일 때만. 요청을 보내는 순간 dirty를 끄고, 요청 중 생긴 변경은 다음 주기에 저장. 실패(네트워크·4xx·5xx, 401 포함)는 dirty를 되살리고 상태 "저장 실패". 상태 문구 키: `posts.blog.autosave_idle/pending/saving/saved/failed`(saved는 `"{저장됨} {saved_at}"`).
- 첫 저장(생성 POST)은 취소하지 않는다. 미리보기·발행이 눌렸을 때 생성이 진행 중이면 끝나기를 기다려 받은 id로 이어 간다. 갱신 PATCH 자동저장은 새 저장·미리보기·발행이 시작되면 취소(AbortController)한다.
- 미리보기: 저장된 글 → PATCH 후 블로그 상세로 SPA 이동 + flash notice `posts.blog.updated`. 새 글 → 생성(진행 중이면 대기, 그 뒤 바뀐 내용은 PATCH) 후 편집기에 머물고 주소만 `history.replaceState`로 `/blog_posts/:id/edit`.
- 발행: (새 글이면 생성 후) `PATCH /api/v1/blog_posts/:id/publish`에 현재 제목·본문을 실어 보낸다. 성공 → 응답 `permalink`로 SPA 이동 + flash notice `posts.blog.published`. 422 → 편집기에 머물고 `errors`를 오류 요약 박스로, 입력은 그대로, 자동저장 재개.
- `?draft_key=` → `GET /api/v1/blog_drafts/:key`로 본문을 받아(서버는 꺼내며 지움) 초기 본문으로 쓰고 dirty로 시작. 404 → 빈 편집기 + flash notice `posts.blog.draft_expired`, dirty 아님.
- 접근: 두 경로 모두 로그인 전용(`SpaController#login_required_page?`). 편집 경로는 셸이 `Post.blog.kept.find_by!(slug: BlogSlug.lookup_key(id))`로 조회해 없거나 휴지통이면 404, 남의 글이면 `feed_path`로 리다이렉트 + alert `posts.blog.forbidden`(지금 Rails와 같음). 공개 캐시 안 함. 셸 제목 `posts.blog.edit_title`.
- API(로그인 필수, 기존 `Api::V1::BaseController` 방식): 남의 글 403 `{error:"forbidden"}`, 없음·휴지통 404 `{error:"not_found"}`. 요청 본문 JSON `{"post":{"title":…, "body":…}}`.
- 문구: SPA 문구는 `web/locales/{ko,ja}.json`에 Rails `config/locales/{ko,ja}.yml` 값 그대로 추가(있으면 재사용): `posts.blog.edit_heading`, `posts.blog.autosave_idle/pending/saving/saved/failed`, `posts.blog.preview`, `posts.blog.publish`, `posts.blog.published`, `posts.blog.updated`, `posts.blog.title_placeholder`, `posts.blog.body_placeholder`, `posts.blog.no_tags`, `posts.blog.status_draft`, `posts.blog.status_published`, `posts.blog.draft_expired`, `posts.show.back_to_feed`.
- 아이콘은 SPA의 기존 아이콘 방식(Hero ArrowLeft에 해당하는 기존 SVG 컴포넌트가 있으면 그것)을 쓴다.
- Ruby 명령 접두 `PGUSER=postgres mise exec -- `, 테스트 DB `TEST_DATABASE_URL=postgres://localhost:5432/ra-news_test_static`. API 응답 모양을 바꾸면 swaggerize와 `SPA_CONTRACT_WRITE=1 …spa_contract_fixtures_spec.rb`(새 fixture만 남기고 시각 변동만 생긴 기존 fixture는 되돌린다).
- wasm 테스트는 테스트 헬퍼 `set_url`/`render_app`을 쓴다(#1283 이후 구조를 따른다). 실제 lexxy는 띄우지 않고 가짜 custom element로 연결만 확인한다. 실제 lexxy(서식·기존 이미지 보존·업로드 차단·자동저장·발행)는 머지 전 사용자가 로그인 상태로 수동 확인한다.
- 커밋 트레일러: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` / `Claude-Session: https://claude.ai/code/session_013Hry69o1KGiptQe6BvLFdm`.

## Review Focus

1. 자동저장 PATCH가 진행 중일 때 발행·미리보기 — 늦은 응답이 상태·내용을 덮지 않는다(PATCH 취소, Task 3 단위 테스트 + Task 4 wasm).
2. 첫 생성 POST가 진행 중일 때 발행 — POST는 한 번만 나가고 그 id로 publish한다(Task 3·4 테스트).
3. 저장 실패(네트워크·422·401) — 상태 "저장 실패", 다음 주기에 다시 저장(Task 3 테스트). 401에도 로그인으로 보내지 않는다(작성 중 본문을 잃지 않게, 내 결정).
4. 발행 검증 실패(빈 제목·빈 본문) — 편집기에 머물고 오류 목록, 입력 유지(Task 1 rswag 422 + Task 4 wasm).
5. 남의 글·휴지통 글 편집 주소 직접 진입 — 셸 단계에서 리다이렉트/404(Task 2 테스트), API도 403/404(Task 1).

---

### Task 1: 편집 API

**Files:**
- Modify: `app/controllers/api/v1/blog_posts_controller.rb`(PR A의 컨트롤러에 show·create·update·publish 추가), `app/controllers/api/v1/blog_drafts_controller.rb`(show 추가), `config/routes.rb`(api/v1: `resources :blog_posts, only: %i[index show create update destroy]` + member `patch :publish`; `resources :blog_drafts, only: %i[create show], param: :key`), `spec/requests/api/v1/blog_posts_spec.rb`, `spec/requests/api/v1/blog_drafts_spec.rb`, `spec/requests/spa_contract_fixtures_spec.rb`, `swagger/v1/swagger.yaml`
- Create: `app/serializers/blog_post_editor_serializer.rb`, `web/contract/blog_post_editor.json`(fixture)

**Interfaces:**
- Produces:
  - `GET /api/v1/blog_posts/:id` → `200 {id, title, body, tag_list: [String], status: "draft"|"published", permalink: String}`. `permalink`는 초안도 `/@username/blog/slug`(블로그 상세는 본인 초안도 보여 준다 — 지금 Rails update가 초안에도 이 경로로 보낸다). `body = BlogBody.editor_value(post.body)`, `title`은 저장값 그대로(문자열, nil이면 ""). 대상은 kept 글만.
  - `POST /api/v1/blog_posts` body `{post:{title, body}}` → `201 {id, saved_at}`. 초안·blog 타입, 제목이 비면 `I18n.t("posts.blog.untitled_draft")`(지금 create와 같음). 실패 422 `{errors:[String]}`.
  - `PATCH /api/v1/blog_posts/:id` body `{post:{title, body}}` → `200 {id, saved_at, permalink}`, 실패 422 `{errors}`. `saved_at = l(Time.current, format: :short)`, `permalink`는 show와 같다.
  - `PATCH /api/v1/blog_posts/:id/publish` body `{post:{title, body}}`(post 없으면 저장값으로 발행) → `200 {id, permalink}`(발행 후 slug 기준 `/@username/blog/slug`). `ActiveRecord::RecordInvalid` → 422 `{errors}`.
  - `GET /api/v1/blog_drafts/:key` → `200 {body}`(`BlogDrafts.take(user: current_user, key:)`, 꺼내며 지움), 없으면 404 `{error:"not_found"}`.
  - 공통: show·update·publish는 kept 글만(아니면 404), 남의 글 403. 허용 파라미터는 `title`, `body`(`tag_list`는 받지 않는다 — 편집 UI에 없다).

- [ ] **Step 1: 실패 테스트(rswag)**
  - show: 본인 초안 → 200, `body`가 `BlogBody.editor_value` 결과와 같다(이미지 figure가 lexxy 첨부로 바뀐 글 1건으로 확인), `permalink` = `/@<username>/blog/<slug>`; 남의 글 403; 휴지통 글 404; 비로그인 401.
  - create: 제목 빈 값 → 201, 생성된 글 제목 = untitled_draft, status draft, post_type blog; 응답 `saved_at` 문자열; 제목·본문 둘 다 비면 422 `errors`에 `posts.blog.errors.blank_draft` 문구(모델 검증 그대로 — 실제 동작을 먼저 확인하고 그에 맞춘다).
  - update: 200 + 값 반영, 응답 `permalink`; 남의 글 403(값 불변); 휴지통 404.
  - publish: 초안 + 새 제목·본문 → 200, status published, `permalink`가 새 slug; 빈 제목 → 422 `errors`, status draft 그대로; 남의 글 403; 휴지통 404.
  - blog_drafts show: stash 후 GET → 200 `{body}`, 같은 키 두 번째 GET → 404; 남의 키(다른 사용자로 stash) → 404.
  - contract: `capture 'blog_post_editor', '/api/v1/blog_posts/<초안 slug>'`.
- [ ] **Step 2: 실패 확인** — 해당 rspec 파일들 FAIL(라우팅).
- [ ] **Step 3: 구현** — PR A의 조회 헬퍼(액션별 스코프 + 소유자 403)를 확장한다. 연합 부수효과는 모델 콜백 그대로.
- [ ] **Step 4: 통과 확인** — 스펙 PASS, swaggerize, contract fixture 생성, rubocop, `srb tc`.
- [ ] **Step 5: 커밋** — `feat(api): 블로그 편집기 조회·생성·저장·발행과 초안 보관본 조회 API를 추가한다`

### Task 2: 편집기 셸 접근 제한(Rails)

**Files:**
- Modify: `config/routes.rb`(SPA 블록에 `get "blog_posts/new", to: "spa#show", format: false, defaults: { spa_page: "blog_new" }, as: :new_blog_post`, `get "blog_posts/:id/edit", to: "spa#show", format: false, defaults: { spa_page: "blog_edit" }, as: :edit_blog_post`. 기존 Rails `get "blog_posts/new"`와 `resources :blog_posts`의 `:edit`는 이 Task에서 지운다 — 같은 경로 이름을 SPA 블록이 정의한다. `:create`·`:update`·`publish` HTML 라우트는 Task 5에서 지운다), `app/controllers/spa_controller.rb`(`login_required_page?`에 `blog_new`·`blog_edit`; `before_action :authorize_blog_edit, if: -> { params[:spa_page] == "blog_edit" }` — 조회·404·피드 리다이렉트+alert, `redirect_to_profile_unless_owner`와 같은 자리), `app/controllers/concerns/spa_meta.rb`(두 페이지 제목 `posts.blog.edit_title`, `TITLE_ONLY_PAGES`에 추가), `app/controllers/blog_posts_controller.rb`(new·edit 액션 삭제)
- Test: `test/controllers/spa_controller_test.rb`, `spec/requests/api/v1/meta_spec.rb`(두 경로 title), `test/controllers/blog_posts_controller_test.rb`(new·edit HTML 테스트 제거)

**Interfaces:**
- Produces: 두 경로의 로그인 전용 SPA 셸(일반 셸과 같은 head — lexxy·importmap·CSRF를 싣지 않는다).

- [ ] **Step 1: 실패 테스트** — `spa_controller_test.rb`:
  - 로그인 `get new_blog_post_path` → 200, SPA 셸, title = `I18n.t("posts.blog.edit_title")`, Cache-Control에 public 없음.
  - `get new_blog_post_path(draft_key: "x")` → 200(셸은 키를 소비하지 않는다).
  - 본인 초안 `get edit_blog_post_path(slug)` → 200 SPA 셸. 남의 글 → `feed_path`로 302 + flash alert `posts.blog.forbidden`. 휴지통 글·없는 slug → 404.
  - 비로그인 두 경로 → 로그인으로 302, `user_return_to` 저장.
- [ ] **Step 2: 실패 확인** — `bin/rails test test/controllers/spa_controller_test.rb`.
- [ ] **Step 3: 구현** — 위 Files대로.
- [ ] **Step 4: 통과 확인** — 관련 테스트, meta_spec, rubocop, `srb tc`, `bin/packwerk check`.
- [ ] **Step 5: 커밋** — `feat(spa): 블로그 편집기 경로를 로그인 전용 SPA 셸로 넘긴다`

### Task 3: 편집 상태 기계와 API 연결(SPA, 화면 없음)

**Files:**
- Create: `web/src/pages/blog_editor/autosave.rs`(순수 상태 기계, 호스트 단위 테스트 포함), `web/src/pages/blog_editor/mod.rs`
- Modify: `web/src/api.rs`(취소 가능한 JSON 전송), `web/src/types.rs`(편집 API 타입과 계약 역직렬화 테스트), `web/src/pages/mod.rs`

**Interfaces:**
- Consumes: Task 1 응답 모양, `web/contract/blog_post_editor.json`.
- Produces:
  - `types::{BlogPostEditor { id: String, title: String, body: String, tag_list: Vec<String>, status: String, permalink: String }, BlogPostSaved { id: String, saved_at: String, permalink: Option<String> }, BlogPostPublished { id: String, permalink: String }, BlogDraftBody { body: String }, PostErrors { errors: Vec<String> }}`
  - `api::send_json_abortable<T, B>(method: Method, api_base: &str, path: &str, body: &B, signal: Option<&web_sys::AbortSignal>) -> Result<T, ApiError>`; 취소되면 `ApiError::Aborted`(새 변형). 422 본문 `{errors}`는 기존 `ApiError` 체계에서 오류 목록을 꺼낼 수 있어야 한다(기존 `Invalid { messages, .. }`가 맞으면 재사용).
  - `api::blog_draft_path(key: &str) -> String` = `/blog_drafts/<encoded>`; `BLOG_POSTS_PATH`·`blog_post_path(slug, suffix)`(PR A) 재사용, suffix `"/publish"` 추가 사용.
  - `autosave::{Autosave, SaveStatus, SaveRequest, SaveOutcome}`:
    - `SaveStatus = Idle | Pending | Saving | Saved(String) | Failed`
    - `SaveRequest = Create | Update { id: String, ticket: u32 }`
    - `Autosave::new(id: Option<String>, dirty: bool) -> Self` (dirty면 상태 Pending)
    - `mark_dirty(&mut self)` → Pending
    - `tick(&mut self) -> Option<SaveRequest>`: dirty가 아니거나 생성이 진행 중이면 None. 아니면 dirty를 끄고 Saving으로, id 없으면 `Create`(생성 진행 중 표시), 있으면 새 `ticket`의 `Update`(이전 Update는 호출부가 취소).
    - `finish(&mut self, outcome: SaveOutcome)`: `Created { id, saved_at }` → id 저장·Saved; `Updated { ticket, saved_at }` → 최신 ticket일 때만 Saved; `Failed { ticket: Option<u32> }` → 최신 요청일 때만 dirty 복구 + Failed; `Aborted` → 무시.
    - `id(&self) -> Option<&str>`, `creating(&self) -> bool`, `status(&self) -> &SaveStatus`, `dirty(&self) -> bool`.
  - 상태 문구 키 매핑 `SaveStatus::message_key(&self) -> &'static str`.

- [ ] **Step 1: 실패 테스트**(호스트 `cargo test`, `autosave.rs` 안):
  - `new_clean_editor_never_saves_until_dirty`: `tick()` == None, 상태 Idle.
  - `dirty_new_post_creates_once_while_creation_in_flight`: dirty → tick == Some(Create); mark_dirty → tick == None(생성 대기); `finish(Created{id:"d1",saved_at:"12:00"})` → id "d1", 상태 Saved("12:00"), dirty 참이므로 다음 tick == Some(Update{id:"d1",..}).
  - `stale_update_result_is_ignored`: Update ticket 1 시작 → mark_dirty → Update ticket 2 시작 → finish(Updated{ticket:1}) 상태 Saving 그대로 → finish(Updated{ticket:2}) Saved.
  - `failure_restores_dirty`: Update 시작 → finish(Failed{ticket:Some(t)}) → 상태 Failed, dirty 참, 다음 tick이 다시 Update.
  - `create_failure_allows_retry_create`: Create → finish(Failed{ticket:None}) → creating 거짓, 다음 tick == Some(Create).
  - `aborted_is_ignored`.
  - `types.rs`: `blog_post_editor_contract_deserializes`(include_str 계약).
  - `api.rs`: `builds_blog_draft_path`.
- [ ] **Step 2: 실패 확인** — `cargo test --manifest-path web/Cargo.toml`.
- [ ] **Step 3: 구현.** `send_json_abortable`은 기존 `send_json`/`send_request`와 같은 헤더·CSRF·오류 매핑을 쓰고 `abort_signal`만 더한다(중복 없이 공용 경로로).
- [ ] **Step 4: 통과 확인** — `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`(호스트·wasm32), `cargo test`.
- [ ] **Step 5: 커밋** — `feat(spa): 블로그 편집기 자동저장 상태 기계와 취소 가능한 저장 요청을 추가한다`

### Task 4: 편집기 화면(SPA)

**Files:**
- Create: `web/src/pages/blog_editor/page.rs`(화면·흐름), `web/src/components/lexxy_editor.rs`(`<lexxy-editor>` 연결과 lexxy 번들 동적 로드), `web/package.json`·`web/package-lock.json`(`@37signals/lexxy` 1.0.4 고정, 피어 `@rails/activestorage`, devDependency `esbuild`; 스크립트 `npm run vendor:lexxy`), `web/vendor/lexxy/lexxy-<버전>.js`(esbuild `--bundle --format=esm --minify`로 만든 단일 파일, 커밋한다), `web/vendor/lexxy/lexxy-<버전>.css`(패키지 `dist/stylesheets/lexxy.css` 사본), `web/vendor/lexxy/README.md`(재생성 방법 3줄)
- 번들 공급 결정(내 결정): trunk·Docker web 스테이지에 Node를 넣지 않으려고 번들을 커밋한다. 재현성은 CI `web` 잡에 `actions/setup-node` + `npm ci && npm run vendor:lexxy && git diff --exit-code vendor/`를 추가해 지킨다. `index.html`에 `<link data-trunk rel="copy-dir" href="vendor/lexxy" />`(해시 없는 경로라 파일 이름에 버전을 넣는다). 로드는 `#[wasm_bindgen(inline_js = ...)]`의 `import(url)` 한 줄과 `<link rel=stylesheet>` 추가로 하고, URL은 `Config`의 기존 자산 기준 경로(`/spa-assets/`)에서 만든다 — 한 번만 로드(이미 정의돼 있으면 `customElements.get("lexxy-editor")`로 건너뜀). 로드 실패 시 편집기 자리에 오류 알림.
- Modify: `web/src/app.rs`(Route `/blog_posts/new`·`/blog_posts/:id/edit` → 편집기 화면, `is_spa_path`에 두 경로 추가 — 기존 `/blog_posts/x/edit`가 SPA 경로가 아니라는 테스트는 뒤집는다), `web/src/components/feed_composer.rs`(블로그로 넘기기를 서버 이동 대신 SPA 이동으로), `web/src/pages/post_show.rs`·`web/src/pages/blog_manage.rs`(편집 링크가 SPA 이동이 되는지 확인 — 일반 `<a>`면 그대로), `index.html`, `.github/workflows/ci.yml`, `web/src/pages/blog_editor/mod.rs`, `web/src/components/mod.rs`, `web/style/app.css`(Rails `app/assets/tailwind/site.css`의 `lexxy-editor.post-composer-editor { … }` 토큰 오버라이드 블록 사본(런타임에 Rails 파일을 참조하지 않는다) — 참조 토큰이 `web/style/tokens.css`에 있는지 확인. 그리고 lexxy 툴바의 파일 업로드 버튼을 숨기는 규칙 — 셀렉터·`lexxy:file-accept`·`attachments` 동작은 lexxy 공식 문서(Context7)로 확인하고 젬 소스는 읽지 않는다), `web/locales/{ko,ja}.json`
- Test: `web/tests/web.rs`

**Interfaces:**
- Consumes: Task 3의 `Autosave`·API 함수·타입, Task 2의 셸.
- Produces:
  - `#[component] LexxyEditor(initial_value: String, placeholder: String, node_ref: NodeRef<html::Custom<…>>(또는 web_sys::HtmlElement 핸들), on_change: Callback<()>) -> impl IntoView` — 값 읽기 `fn lexxy_value(el) -> String`(프로퍼티 `value`, 없으면 속성). 요소에 `lexxy:file-accept` 리스너를 달아 늘 `prevent_default()`한다.
  - `pages::blog_editor::BlogEditorPage` — 경로 파라미터 `id`가 없으면 새 글(`?draft_key=` 처리), 있으면 `GET /blog_posts/:id`로 초기값.
  - 타이머 주입: 문맥 `AutosaveInterval(u32 /*ms*/)`, 기본 30000. 테스트는 짧은 값을 준다.

- [ ] **Step 1: 실패 테스트**(wasm, `web/tests/web.rs`; 테스트 시작 시 `customElements.define("lexxy-editor", …)`로 `value` 프로퍼티를 가진 가짜 요소를 한 번만 정의하는 헬퍼, ):
  - `blog_editor_new_renders_rails_structure`: `/blog_posts/new` → `h1.sr-only` = `블로그 쓰기`, 상태 `자동 저장 준비됨`, 버튼 `미리보기`·`발행`, `lexxy-editor`의 class·`toolbar`, `data-direct-upload-url` 속성 없음, 하단 `태그 없음`·`초안`, 피드 링크 href `/feed`. 요청 없음.
  - `blog_editor_edit_loads_post`: `/blog_posts/d1/edit`, GET 계약 응답 → 제목 입력 값, `lexxy-editor` `value` 속성 = 계약 body.
  - `blog_editor_autosaves_only_when_dirty`: 짧은 주기 → 변경 전 요청 없음 → 가짜 요소에 `lexxy:change` 발생 → 상태 `저장 대기 중` → `PATCH /api/v1/blog_posts/d1` 1회, 본문에 가짜 요소의 현재 value → 상태 `저장됨 <saved_at>`.
  - `blog_editor_new_post_creates_then_updates`: 새 글 입력 → `POST /api/v1/blog_posts` 1회 → 다시 입력 → `PATCH /api/v1/blog_posts/<응답 id>`.
  - `blog_editor_publish_waits_for_inflight_create`: 생성 응답을 지연시키는 mock → 입력 → 주기 경과(POST 진행 중) → `발행` 클릭 → POST 총 1회, 응답 뒤 `PATCH …/<id>/publish` 1회 → 주소가 응답 permalink, flash `글을 발행했습니다.`.
  - `blog_editor_preview_new_post_stays_and_replaces_url`: 새 글 → `미리보기` → POST 1회 → 주소 `/blog_posts/<id>/edit`, 편집기 그대로.
  - `blog_editor_preview_saved_post_navigates_with_updated`: `/blog_posts/d1/edit` → `미리보기` → PATCH → 주소 = PATCH 응답 `permalink`, flash `글을 수정했습니다.`.
  - `blog_editor_publish_validation_errors_stay`: publish 422 `{"errors":["제목을 입력하세요"]}` → 주소 그대로, 오류 박스에 문구, 제목·본문 유지.
  - `blog_editor_draft_key_loads_body_dirty`: `/blog_posts/new?draft_key=k` → `GET /api/v1/blog_drafts/k` → `value` 속성 = body, 상태 `저장 대기 중`.
  - `blog_editor_expired_draft_key_shows_notice`: 404 → flash `posts.blog.draft_expired` 문구, 상태 `자동 저장 준비됨`.
  - `blog_editor_loads_lexxy_once`: lexxy 로더를 테스트용으로 바꿔 끼울 수 있게 하고(문맥 주입), 편집기를 두 번 그려도 로드 호출 1회; 이미 `lexxy-editor`가 정의돼 있으면 0회.
  - `blog_editor_reached_by_spa_navigation`: `/feed`에서 블로그로 넘기기 → 전체 페이지 이동 없이(ServerNavigate 기록 없음) 주소 `/blog_posts/new?draft_key=…`.
  - `blog_editor_rejects_file_uploads`: 가짜 요소에 cancelable `lexxy:file-accept` CustomEvent를 보내면 `defaultPrevented`가 참.
  - `blog_editor_autosave_failure_shows_failed_and_retries`: PATCH 503 → `저장 실패` → 다음 주기 PATCH 재시도. 401도 같은 결과이고 로그인 이동이 없다.
- [ ] **Step 2: 실패 확인** — wasm 테스트 크레이트 컴파일 실패/테스트 실패(컨트롤러가 브라우저로 실행).
- [ ] **Step 3: 구현.** 결정 사항:
  - 미리보기 후 이동처는 PATCH 응답의 `permalink`다(POST 생성 응답에는 없다 — 새 글 미리보기는 편집기에 머문다).
  - 타이머는 화면이 사라지면 멈춘다(on_cleanup). 미리보기·발행 시작 시 타이머 중지 + 진행 중 Update 취소, 새 글 미리보기 성공 후 재개, 발행 422 후 재개.
  - 버튼은 진행 중 비활성(연타 시 요청 하나).
  - 오류 박스 클래스는 `blog_editor.rb#error_summary`와 같다.
- [ ] **Step 4: 통과 확인** — `cargo fmt --check`, clippy(호스트·wasm32), `cargo test`, wasm(컨트롤러 실행).
- [ ] **Step 5: 커밋** — `feat(spa): 블로그 편집기 화면을 SPA에 추가하고 lexxy를 연결한다`

### Task 5: Rails 편집기 삭제와 문서

**Files:**
- Delete: `app/views/blog_posts/edit.rb`, `app/components/posts/blog_editor.rb`, `app/javascript/controllers/blog_autosave_controller.js`, `app/controllers/blog_posts_controller.rb`(create·update·publish만 남았으면 통째로), 관련 테스트(`test/controllers/blog_posts_controller_test.rb` — 행동은 Task 1 rswag가 덮는다)
- Modify: `config/routes.rb`(`resources :blog_posts` HTML 블록 삭제), `test/controllers/web_only_formats_test.rb`, `test/system/blog_posts_test.rb`(Rails 편집기를 전제한 시나리오는 삭제하거나 SPA 셸 진입 확인으로 축소 — 시스템 테스트는 wasm 빌드가 없어 SPA 화면을 그리지 못한다), `test/system/highlight_contrast_test.rb`(편집기 사용 부분 확인 후 SPA 블로그 상세 등 다른 화면으로 대체하거나 삭제, 이유를 커밋에), `config/locales/{ko,ja,en}.yml`(Rails에서 더 쓰지 않는 `posts.blog.*`·`profiles.blog_list.*` 키 삭제 — `manage_title`·`edit_title`·`forbidden`·`draft_stash_failed`·`untitled_draft`·`errors.blank_draft` 등 서버가 아직 쓰는 키는 grep으로 확인해 남긴다), `AGENTS.md`(SPA 대체 경로에 `/blog_posts/new`·`/blog_posts/:id/edit`, 삭제된 Phlex에 `Views::BlogPosts::Edit`·`Components::Posts::BlogEditor`·`BlogPostsController`, 롤백 PR 번호 자리, "Rails에 남는 글 쪽 HTML" 문장 갱신, `NameError` 목록에 `new_blog_post_path`·`edit_blog_post_path`), `web/src/types.rs:536` 주석(Rails 편집기 → SPA 편집기)

- [ ] **Step 1: 실패 테스트** — `test/controllers/spa_controller_test.rb`(또는 라우팅 테스트): `POST /blog_posts`, `PATCH /blog_posts/x`, `PATCH /blog_posts/x/publish`가 라우팅되지 않는다(`ActionController::RoutingError`/404).
- [ ] **Step 2: 실패 확인.**
- [ ] **Step 3: 구현** — 위 Files대로. `grep -rn "BlogPostsController\|Views::BlogPosts\|Components::Posts::BlogEditor\|blog-autosave\|blog_autosave\|publish_blog_post_path\|blog_posts_path\b" app test spec config lib` 결과 없음.
- [ ] **Step 4: 통과 확인** — rubocop, `srb tc`, `bin/packwerk check`, `bin/rails zeitwerk:check`, 전체 `bundle exec rspec`, `bin/rails test`, `bin/rake quality`(수치 보고). i18n 정합 테스트가 있으면 통과.
- [ ] **Step 5: 커밋** — `feat(spa): Rails 블로그 편집기를 지우고 편집 경로를 SPA로 넘긴다`
