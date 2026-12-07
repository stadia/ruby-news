# SPA 7단계 A — 블로그 관리 목록 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `/account/blog`(내 블로그 관리 목록)를 SPA 화면으로 옮기고, 목록의 삭제·복원·영구 삭제를 `/api/v1/blog_posts`로 바꾼 뒤 Rails HTML 목록과 그 동작을 지운다.

**Architecture:** 새 `Api::V1::BlogPostsController`가 목록(세 묶음)과 세 관리 동작을 JSON으로 낸다. SPA는 `/account/blog` 화면에서 이를 읽고 페이지 내 확인 대화상자를 거쳐 동작을 보낸다. Rails는 이 경로에 로그인 전용 SPA 셸을 준다. 편집 링크는 아직 Rails 편집기(`/blog_posts/:id/edit`)로 서버 이동한다(PR B에서 SPA로).

**Tech Stack:** Rails 8.1, Alba, rswag, Minitest/RSpec, Leptos 0.9-rc1 CSR, wasm-bindgen-test.

**Spec:** `docs/rubypowers/specs/2026-12-06-spa-7-blog-management-design.md` (이 계획은 PR A 범위)

## Global Constraints

- 목록 구성·정렬은 지금과 같다: drafts = `current_user.posts.blog.draft.kept.order(updated_at: :desc)`, published = `current_user.posts.blog.published.kept.order(published_at: :desc)`, trash = `current_user.posts.blog.discarded.order(updated_at: :desc)`.
- 상태 조건(사용자 결정): soft 삭제는 kept 글만, 복원·영구 삭제는 discarded 글만. 조건이 안 맞거나 없으면 404 `{error:"not_found"}`, 남의 글은 403 `{error:"forbidden"}`, 비로그인 401.
- 연합 부수효과는 모델 콜백 그대로(`discard`/`undiscard`/`destroy`)이며 컨트롤러가 따로 내지 않는다.
- 목록에서 삭제한 뒤에는 목록에 머문다(지금 HTML destroy의 피드 이동은 버린다).
- SPA 마크업·클래스는 `app/views/blog_posts/index.rb`와 같다. 확인은 브라우저 confirm 금지, `post_show.rs`의 페이지 내 대화상자와 같은 동작(포커스 이동, Esc 닫기, Tab 가두기).
- 문구: 아래 키를 Rails `config/locales/{ko,ja}.yml` 값 그대로 `web/locales/{ko,ja}.json`에 추가(이미 있으면 재사용): `posts.blog.manage_heading`, `posts.blog.untitled_draft`, `posts.blog.restore`, `posts.blog.destroy_permanently`, `posts.blog.destroy_permanently_confirm`, `posts.blog.restored`, `posts.blog.destroyed_permanently`, `profiles.blog_list.{drafts,published,trash}_heading`, `profiles.blog_list.{drafts,published,trash}_empty`. 실패 문구는 기존 `posts.blog.delete_failed` 재사용.
- 셸 제목: `posts.blog.manage_title`("블로그 글 관리 | Ruby-News"). 로그인 전용, 공개 캐시 안 함.
- API 응답 모양을 바꾸면 같은 PR에서 `SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb`, swagger는 `RAILS_ENV=test bundle exec rails rswag:specs:swaggerize`.
- Ruby 명령 접두 `PGUSER=postgres mise exec -- `, 테스트 DB는 `TEST_DATABASE_URL=postgres://localhost:5432/ra-news_test_static`(공용 DB를 다른 세션이 씀).
- 커밋 트레일러: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` / `Claude-Session: https://claude.ai/code/session_013Hry69o1KGiptQe6BvLFdm`.

## Review Focus

1. 제목이 빈 초안 — 목록에 `posts.blog.untitled_draft` 문구로 보여야 한다(API는 빈 값 그대로, Task 2 테스트).
2. 동작 실패(403·404·네트워크) — 목록은 그대로, 행 근처나 상단에 `delete_failed` 문구, 대화상자 닫힘(Task 2 테스트).
3. 세션 만료(401) — 목록 읽기·동작 모두 로그인으로 보낸다(Task 2 테스트).
4. 휴지통 아닌 글 영구 삭제·복원, kept 아닌 글 삭제 — 404(Task 1 테스트).
5. 확인 버튼 연타 — 요청 하나만(진행 중 비활성, Task 2 테스트).

---

### Task 1: 블로그 관리 API

**Files:**
- Create: `app/controllers/api/v1/blog_posts_controller.rb`, `app/serializers/blog_post_list_item_serializer.rb`, `spec/requests/api/v1/blog_posts_spec.rb`, `web/contract/blog_posts.json`(fixture 생성)
- Modify: `config/routes.rb`(api/v1), `spec/requests/spa_contract_fixtures_spec.rb`, `swagger/v1/swagger.yaml`

**Interfaces:**
- Produces:
  - `GET /api/v1/blog_posts` → `200 {drafts:[Item], published:[Item], trash:[Item]}`; `Item = {id: String(slug), title: String(빈 문자열 가능), status: "draft"|"published", published_at: String|null(ISO8601), updated_at: String(ISO8601), permalink: String|null(발행 글이고 kept일 때 `/@username/blog/slug`)}`
  - `DELETE /api/v1/blog_posts/:id` → `200 {id}`; `PATCH /api/v1/blog_posts/:id/undiscard` → `200 {id}`; `DELETE /api/v1/blog_posts/:id/permanent` → `200 {id}`
  - 라우트: `resources :blog_posts, only: %i[index destroy] do member { patch :undiscard; delete :permanent } end`(api/v1 안). `:id`는 slug(`BlogSlug.lookup_key` 사용, Rails `set_post`와 같은 조회).

- [ ] **Step 1: 실패 테스트** — rswag 스펙 `spec/requests/api/v1/blog_posts_spec.rb`:
  - index: 세 묶음에 각 상태 글이 정렬대로, 남의 글 없음, 빈 제목 초안은 `title: ""`, 발행 글 `permalink` 존재·초안은 null. 비로그인 401.
  - destroy: kept 초안 → 200, `discarded_at` 설정. 이미 discarded → 404. 남의 글 → 403. 없는 slug → 404.
  - undiscard: discarded → 200, kept로. kept → 404. 남의 글 → 403.
  - permanent: discarded → 200, 레코드 없음. **kept 글 → 404이고 레코드 그대로**. 남의 글 → 403.
  - `spa_contract_fixtures_spec.rb`에 `capture 'blog_posts', '/api/v1/blog_posts'`(로그인, 세 묶음 모두 1건 이상 들어가게 픽스처 준비).
- [ ] **Step 2: 실패 확인** — `bundle exec rspec spec/requests/api/v1/blog_posts_spec.rb` → 라우팅 오류로 FAIL.
- [ ] **Step 3: 구현** — `Api::V1::BaseController` 상속, `before_action :authenticate_user!`(기존 API 관례 확인), 조회는 `Post.blog`에서 액션별 스코프(destroy: kept, undiscard·permanent: discarded) → `find_by!(slug: BlogSlug.lookup_key(params[:id]))`, 소유자 아니면 403. 직렬화는 Alba(`PostSerializer` 관례).
- [ ] **Step 4: 통과 확인** — 스펙 PASS, swaggerize 후 `git diff --stat swagger/` 반영, `SPA_CONTRACT_WRITE=1 ...`로 `web/contract/blog_posts.json` 생성, rubocop·`srb tc` 통과.
- [ ] **Step 5: 커밋** — `feat(api): 블로그 관리 목록과 삭제·복원·영구 삭제 API를 추가한다`

### Task 2: SPA 블로그 관리 화면

**Files:**
- Create: `web/src/components/confirm_dialog.rs`, `web/src/pages/blog_manage.rs`
- Modify: `web/src/pages/post_show.rs`(대화상자를 공용 컴포넌트로 교체), `web/src/types.rs`, `web/src/api.rs`, `web/src/app.rs`(Route `/account/blog`, `is_spa_path`), `web/src/components/mod.rs`, `web/src/pages/mod.rs`, `web/locales/{ko,ja}.json`
- Test: `web/tests/web.rs`, `web/src/types.rs`(계약 역직렬화 단위 테스트)

**Interfaces:**
- Consumes: Task 1의 응답 모양, `web/contract/blog_posts.json`.
- Produces:
  - `types::{BlogPostList { drafts, published, trash: Vec<BlogPostItem> }, BlogPostItem { id: String, title: String, status: String, published_at: Option<String>, updated_at: String, permalink: Option<String> }}`
  - `api::{BLOG_POSTS_PATH: &str = "/blog_posts", blog_post_path(slug: &str, suffix: &str) -> String}`(suffix `""`, `"/undiscard"`, `"/permanent"`)
  - `#[component] ConfirmDialog(open: RwSignal<bool>, message: String, confirm_label: String, pending: Signal<bool>, on_confirm: Callback<()>, trigger: NodeRef<html::Button>) -> impl IntoView` — `post_show.rs` `OwnerControls`의 대화상자 마크업·포커스·키보드 처리를 그대로 옮긴 것.
  - `pages::blog_manage::BlogManagePage`

- [ ] **Step 1: 실패 테스트** — `types.rs` 단위 테스트 `blog_posts_contract_deserializes`(include_str 계약). `app.rs` `is_spa_path("/account/blog")` 참. wasm:
  - `blog_manage_renders_sections_from_api`: 모의 GET 응답(계약) → h1 `블로그 글 관리`, h2 세 개(`작성 중 초안`, `발행됨`, `휴지통`), 빈 제목 초안 행 텍스트가 `posts.blog.untitled_draft` 값, 초안 행 링크 href `/blog_posts/<slug>/edit`, 발행 행 제목 링크 href = `permalink`, 휴지통 행에 `복구`·`완전 삭제` 버튼.
  - `blog_manage_shows_empty_states`: 세 묶음 빈 응답 → 빈 상태 문구 3개.
  - `blog_manage_permanent_delete_confirms_then_refetches`: `완전 삭제` 클릭 → 대화상자(`role=alertdialog`)에 `destroy_permanently_confirm` 문구 → 확인 → `DELETE /api/v1/blog_posts/<slug>/permanent` 1회(연타해도 1회) → 목록 GET 재요청 → flash `destroyed_permanently`.
  - `blog_manage_restore_sends_patch_and_flashes`: `복구` 클릭(확인 없음, 지금처럼) → `PATCH .../undiscard` → 재요청 → flash `restored`.
  - `blog_manage_failed_action_keeps_list`: 삭제 확인 → 404 응답 → 대화상자 닫힘, `delete_failed` 문구, 행 그대로.
  - `blog_manage_unauthorized_redirects_to_login`: GET 401 → 로그인 이동(기존 `redirect_to_login` 테스트 방식).
  - 기존 `post_show` 삭제 대화상자 테스트가 공용 컴포넌트로 바뀐 뒤에도 그대로 통과.
- [ ] **Step 2: 실패 확인** — `cargo test --manifest-path web/Cargo.toml`.
- [ ] **Step 3: 구현** — 화면은 `index.rb` 구조·클래스 그대로(컨테이너 `max-w-2xl mx-auto py-10 px-4 sm:px-6`, 행 `flex items-center justify-between gap-3 rounded-md border border-border-muted bg-app/40 px-3 py-2` 등). 편집 링크는 `rel="external"`이 붙도록 SPA 경로가 아닌 그대로 둔다(`is_spa_path`가 `/blog_posts/..`를 거짓으로 판정). 동작 성공 시 `Flash::push("notice", ...)` 후 목록 재요청. 문구 키 ko·ja 추가.
- [ ] **Step 4: 통과 확인** — `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, wasm-pack test(controller가 브라우저로 실행).
- [ ] **Step 5: 커밋** — `feat(spa): 블로그 관리 목록 화면을 SPA에 추가하고 확인 대화상자를 공용으로 뺀다`

### Task 3: Rails 셸 전환과 HTML 목록·동작 삭제

**Files:**
- Modify: `config/routes.rb`(SPA 블록에 `get "account/blog", to: "spa#show", format: false, defaults: { spa_page: "blog_manage" }, as: :account_blog`, 기존 `get "account/blog"` 삭제, `resources :blog_posts`에서 `:destroy`와 member `undiscard`·`destroy_permanently` 제거), `app/controllers/spa_controller.rb`(`login_required_page?`에 `blog_manage`), `app/controllers/concerns/spa_meta.rb`(`spa_titled_meta`에 `"blog_manage" => "posts.blog.manage_title"`), `app/controllers/blog_posts_controller.rb`(index·destroy·undiscard·destroy_permanently 삭제, `set_post`/`authorize_owner!` only 목록 정리), `AGENTS.md`
- Delete: `app/views/blog_posts/index.rb`
- Test: `test/controllers/blog_posts_controller_test.rb`(삭제된 액션 테스트 제거 — 해당 행동은 Task 1 스펙이 덮는다), `test/controllers/spa_controller_test.rb`, `test/controllers/web_only_formats_test.rb`(목록 경로 라벨), `spec/requests/api/v1/meta_spec.rb`

**Interfaces:**
- Consumes: Task 2의 SPA 화면(셸이 `/account/blog`를 넘긴다).

- [ ] **Step 1: 실패 테스트** — `spa_controller_test.rb`: 로그인 `get account_blog_path` → 200, SPA 스크립트 포함, `title` = `I18n.t("posts.blog.manage_title")`, `Cache-Control`에 public 없음. 비로그인 → 로그인으로 302, `session["user_return_to"] == "/account/blog"`. `meta_spec.rb`: `/account/blog` title.
- [ ] **Step 2: 실패 확인** — `bin/rails test test/controllers/spa_controller_test.rb`.
- [ ] **Step 3: 구현** — 위 Files대로. `users/edit.rb`의 `account_blog_path` 링크는 경로 이름 유지로 그대로 동작.
- [ ] **Step 4: 통과 확인** — 관련 테스트, `grep -rn "Views::BlogPosts::Index\|undiscard_blog_post_path\|destroy_permanently_blog_post_path" app test spec` 결과 없음, rubocop, `srb tc`, `bin/packwerk check`, `bin/rails zeitwerk:check`. 전체 `bundle exec rspec`, `bin/rails test`, `bin/rake quality`.
- [ ] **Step 5: 커밋** — `feat(spa): 블로그 관리 목록 셸을 SPA로 넘기고 Rails 목록과 관리 동작을 지운다`
