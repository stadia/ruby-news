# SPA 8단계 C — 계정 편집·비밀번호 변경 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `/account/edit`(아바타·이름·이메일·locale)과 `/account/password`(비밀번호 변경)를 SPA 화면으로 옮기고, 처리를 `/api/v1/account` API로 두며, Rails 화면·HTML 수정 엔드포인트(`PATCH|PUT /account`)를 지운다.

**Architecture:** 로그인 후 API라 `/api/v1/account`(기존 `resource :account` 확장)에 둔다. 계정 수정은 아바타 때문에 multipart라 JSON CSRF 면제를 받지 못한다 — 계정 셸 head에 `csrf-token` meta를 싣고 SPA가 `X-CSRF-Token` 헤더를 붙인다(설계의 CSRF 결정). 성공하면 PR B와 같이 서버가 flash를 세션에 넣고 `{redirect_to:"/account/edit"}`을 돌려주며 SPA가 전체 이동한다(locale이 바뀌어도 새 셸이 맞게 잡는다). 검증 실패는 PR B의 422 `validation_failed`(+`fields`) 모양과 SPA `submit_form`·`ErrorSummary`·`FieldError`를 그대로 쓴다.

**Tech Stack:** Rails 8.1, Devise, Active Storage, rswag, Minitest/RSpec, Leptos 0.9-rc1 CSR, gloo-net/web-sys FormData, wasm-bindgen-test.

**Spec:** `docs/rubypowers/specs/2026-12-07-spa-8-account-auth-design.md` (PR 3 범위). PR 1 #1294, PR 2 #1295 머지됨.

## Global Constraints

- 동작은 지금 Rails와 같다(`Users::RegistrationsController#update`·`update_user_password`·`update_account_with_avatar`):
  - 계정 수정 허용 파라미터 `name email locale avatar remove_avatar`. `remove_avatar`가 참이면 `remove_avatar!`, `avatar`가 있으면 attach, 한 트랜잭션에서 저장 실패 시 롤백. 성공 flash: 이메일이 바뀌어 `pending_reconfirmation?`이면 `devise.registrations.update_needs_confirmation`, 아니면 `devise.registrations.updated`. 이동처 `/account/edit`.
  - 비밀번호 변경은 `update_with_password(current_password, password, password_confirmation)` 후 `bypass_sign_in`(세션 유지). 성공 flash `devise.registrations.updated`, 이동처 `/account/edit`.
- 응답: 성공 200 `{redirect_to: "/account/edit"}` + `flash[:notice]`(PR B `AuthJsonResponses`와 같은 방식, 재사용 가능하면 재사용), `Cache-Control: no-store`. 실패 422 `{error:"validation_failed", messages, fields}`. 비로그인 401(기존 JSON 실패 앱).
- CSRF: `PATCH /api/v1/account`는 multipart(JSON 아님)라 기존 `skip_csrf_for_api_request?`(JSON 또는 Bearer만 면제)에 걸리지 않으므로 CSRF 토큰이 필요하다 — 이 성질을 바꾸지 않는다(테스트로 고정). `PUT /api/v1/account/password`는 JSON이라 면제된다. Bearer 요청은 둘 다 면제(기존 규칙).
- `UserSerializer`에 `locale`을 더한다(본인 전용 직렬화 — 사용처는 계정 조회와 로그인 응답뿐, 필드 추가만이라 모바일 호환). SPA `types::User`도 `locale: Option<String>`.
- 화면 마크업·문구는 지울 Phlex와 같다: 계정 편집 = `Views::Users::Edit` + `Components::Users::Form`(persisted 분기: Card, Header(아바타 이미지 또는 이니셜, `users.form.edit_heading`, 이메일), ErrorMessages, PersistedFields(아바타 파일 입력 `accept="image/png,image/jpeg,image/webp,image/gif"` + 힌트, 아바타가 있을 때만 "아바타 삭제" 체크박스, 이름, 이메일, locale 선택(빈 값 = `users.form.locale_auto`, ko/ja/en 라벨 `users.form.locale_options.*`)), Actions(비밀번호 변경 링크 + Key 아이콘, 프로필로 돌아가기 링크 + ChevronLeft, 저장 버튼 + ArrowLongRight)) + 아래 블로그 관리 링크(`users.edit.blog_link` → `/account/blog`). 비밀번호 = `Views::Users::Password` + `Components::Users::PwdForm`(이니셜 아바타 + 이메일, 오류 요약, 현재·새·확인 비밀번호, 돌아가기 → `/account/edit`, 저장). 원본은 Task 2 이전 커밋에서 `git show <base>:app/components/users/...`로 본다. 44px 터치 영역은 지킨다.
- 셸: `/account/edit`·`/account/password`는 로그인 전용(비로그인은 로그인으로 — 기존 `login_required_page?` 방식), 공개 캐시 안 함 + `no-store`, head에 `csrf_meta_tags`(로그인 셸 외 계정 셸에도). 제목 `users.edit.title`, `users.password.title`.
- 헬퍼 이름 `edit_user_registration`·`account_password`는 유지한다(Rails 헤더 메뉴, 계정 API `links.settings`가 쓴다). `DELETE /account`(UI 없는 계정 삭제)는 손대지 않는다(설계 결정).
- SPA 문구는 `web/locales/{ko,ja}.json`에 Rails 번역값 그대로. 아이콘은 `components/icon.rs`(Key, ChevronLeft가 없으면 Heroicons outline path 추가).
- Ruby 명령 접두 `PGUSER=postgres mise exec -- `, 테스트 DB `TEST_DATABASE_URL=postgres://localhost:5432/ra-news_test_static`. API 모양을 바꾸면 swaggerize와 `SPA_CONTRACT_WRITE=1 …spa_contract_fixtures_spec.rb`.
- 커밋 트레일러: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` / `Claude-Session: https://claude.ai/code/session_013Hry69o1KGiptQe6BvLFdm`.

## Review Focus

1. CSRF — 토큰 없는 multipart `PATCH /api/v1/account`(쿠키 로그인)는 거부되고, 셸 meta의 토큰을 실은 요청은 통과한다(Task 1 테스트, Task 4 wasm에서 헤더 단언).
2. 아바타 — 이미지가 아닌 파일은 422 `fields.avatar`이고 기존 아바타·다른 필드가 바뀌지 않는다(트랜잭션 롤백). 삭제 체크와 새 파일을 함께 보내도 지금과 같은 결과(Task 1).
3. 이메일 변경 — `unconfirmed_email`이 생기고 `update_needs_confirmation` 문구, 로그인 유지(Task 1).
4. 비밀번호 변경 후 세션 유지 — 같은 쿠키로 `GET /api/v1/account` 200(Task 1). 현재 비밀번호가 틀리면 422 `fields.current_password`, 비밀번호 불변.
5. 실패 뒤 화면 — 422면 입력값 유지(비밀번호 칸은 비움), 오류 요약·필드 오류 표시, 중복 제출 차단(Task 3·4).

---

### Task 1: 계정 수정·비밀번호 변경 API

**Files:**
- Modify: `app/controllers/api/v1/account_controller.rb`, `config/routes.rb`(`resource :account, only: %i[show update]` + `put "account/password", to: "account#update_password"` 또는 같은 의미의 라우트 — 헬퍼 이름 `api_v1_account_password`), `app/serializers/user_serializer.rb`(`locale`), `swagger/v1/swagger.yaml`, `spec/requests/spa_contract_fixtures_spec.rb`, `web/contract/*`(계정·로그인 fixture 재생성 — `locale` 추가만)
- Create/Modify: `spec/requests/api/v1/account_spec.rb`(기존이면 확장)

**Interfaces:**
- Produces: `PATCH /api/v1/account` multipart `user[name] user[email] user[locale] user[avatar] user[remove_avatar]` → 200 `{redirect_to:"/account/edit"}` + flash / 422; `PUT /api/v1/account/password` JSON `{user:{current_password,password,password_confirmation}}` → 200 `{redirect_to:"/account/edit"}` + flash / 422. 422 렌더는 PR B의 `AuthJsonResponses`를 include해 쓰거나 같은 모양으로.

- [ ] **Step 1: 실패 테스트(rswag)** — Review Focus 1~4 전부: CSRF(`ActionController::Base.allow_forgery_protection = true`로 켠 예제 — 토큰 없는 multipart 쿠키 요청 거부, 세션의 토큰을 `X-CSRF-Token`으로 실으면 200; 기존 `csrf_protection_test.rb` 방식 참고), 이름·locale 변경 200 + flash `devise.registrations.updated`, 이메일 변경 → `unconfirmed_email` + flash `update_needs_confirmation`, 아바타 업로드(`fixture_file_upload` PNG) → attached, `remove_avatar=1` → purged, 이미지 아닌 파일 → 422 `fields.avatar` + 이름 불변, 잘못된 locale → 422 `fields.locale`, 비로그인 401; 비밀번호: 성공 200 후 `GET /api/v1/account` 200 + 새 비밀번호로 `valid_password?`, 틀린 현재 비밀번호 422 `fields.current_password` + 비밀번호 불변. `GET /api/v1/account`의 `user.locale`.
- [ ] **Step 2: 실패 확인** — `… bundle exec rspec spec/requests/api/v1/account_spec.rb` FAIL.
- [ ] **Step 3: 구현** — 위 Global Constraints. 아바타 로직은 지금 `update_account_with_avatar`와 같게(Task 2가 Rails 쪽을 지우므로 옮겨 온다).
- [ ] **Step 4: 통과 확인** — `bundle exec rspec spec/requests`, `bin/rails test test/controllers`, srb tc, rubocop.
- [ ] **Step 5: 계약** — swaggerize, fixture 재생성(의도한 `locale` 추가만 남긴다).
- [ ] **Step 6: 커밋** — `feat(api): 계정 수정·비밀번호 변경 API를 더한다`

### Task 2: 셸 전환과 Rails 화면 제거

**Files:**
- Modify: `config/routes.rb`, `app/controllers/spa_controller.rb`, `app/controllers/concerns/spa_meta.rb`, `app/views/spa/head.rb`(CSRF meta를 OAuth 목록과 따로 켤 수 있게, 예: `csrf: true`), `app/controllers/users/registrations_controller.rb`(destroy만 남김), `test/controllers/spa_controller_test.rb`, `spec/requests/api/v1/meta_spec.rb`, `test/components/layout_nav_bar_test.rb`, `test/system/design_theme_test.rb`, `test/system/push_notifications_test.rb`, 그 밖에 지운 화면 HTML을 기대하는 테스트
- Delete: `app/views/users/{edit,password}.rb`, `app/components/users/form.rb`, `app/components/users/form/*.rb`, `app/components/users/pwd_form.rb`(다른 사용처 없음 확인), 관련 DSL RBI, 쓰이지 않게 된 로케일 키(SPA가 쓸 ko·ja 값은 보고서 표로 남긴다)

**Interfaces:**
- Produces(라우트): SPA 블록에 `get "account/edit", to: "spa#show", format: false, defaults: {spa_page: "account_edit"}, as: :edit_user_registration`, `get "account/password", … spa_page: "account_password", as: :account_password`. devise_scope에서 `account/edit`·`account/password` GET과 `match "account"`(PATCH/PUT) 제거, `delete "account"`는 남김. 셸: 두 페이지 로그인 전용(`login_required_page?`에 추가), `no-store`, head에 csrf meta, 제목.

- [ ] **Step 1: 실패 테스트** — 두 경로 비로그인 → 로그인 리다이렉트, 로그인 → 200 셸 + 제목 + `csrf-token` meta + `no-store`; `PATCH /account`·`PUT /account` 라우트 없음; `DELETE /account`는 그대로 동작(기존 테스트); nav bar 설정 링크 `/account/edit` 유지. `layout_nav_bar_test`·`push_notifications_test`·`design_theme_test`가 `edit_user_registration_path`의 Rails 화면을 기대하면 아직 Rails 레이아웃인 화면(예: `oauth_result_path(provider: "slack", success: "true")` 또는 `new_user_oauth_registration_path`)으로 옮긴다. `design_theme_test`의 카드 모서리 테스트는 `rounded-2xl` 카드가 남은 Rails 화면이 없으면 지우고 이유를 보고서에 쓴다.
- [ ] **Step 2: 실패 확인.**
- [ ] **Step 3: 구현.**
- [ ] **Step 4: 통과 확인** — `bin/rails test`(시스템 제외), `bundle exec rspec spec/requests`, zeitwerk·srb tc·packwerk·rubocop.
- [ ] **Step 5: 커밋** — `feat(spa): 계정 편집·비밀번호 화면 경로를 SPA 셸로 바꾸고 Rails 화면을 지운다`

### Task 3: SPA 비밀번호 변경 화면과 CSRF 헤더

**Files:**
- Create: `web/src/pages/account_password.rs`
- Modify: `web/src/api.rs`, `web/src/types.rs`(`User.locale`), `web/src/components/oauth_buttons.rs`(CSRF meta 읽기를 공용 함수로 — 예 `api::csrf_token() -> Option<String>`), `web/src/pages/mod.rs`, `web/src/app.rs`(`/account/password` — `/:handle/:tab?`보다 앞), `web/locales/{ko,ja}.json`, `web/tests/web.rs`

**Interfaces:**
- Produces: `api::csrf_token() -> Option<String>`(셸 `csrf-token` meta), `api::submit_multipart(api_base: &str, method: Method, path: &str, body: web_sys::FormData) -> Result<FormRedirect, FormError>`(같은 응답 해석 `FormError::from_response`, `X-CSRF-Token` 헤더, Content-Type은 브라우저가 boundary와 함께 정하게 두기), `pages::account_password::AccountPasswordPage`.

- [ ] **Step 1: 실패 테스트(wasm, 접두 `account_password_`)** — 화면 구성(h1·부제·이니셜·이메일(계정 API에서)·세 칸 `autocomplete`·돌아가기 `/account/edit`·저장), 성공 → `PUT /api/v1/account/password` 본문 `{"user":{"current_password","password","password_confirmation"}}` + `ServerNavigate` `/account/edit`, 422 `fields.current_password` → 요약 + 필드 오류 + 세 칸 모두 비움, 중복 제출 차단. 호스트/wasm: `csrf_token()`이 meta 값을 읽는다.
- [ ] **Step 2~4** — 컨트롤러가 `wrun.sh account_password_`; 구현자는 `cargo fmt/clippy/test` + `cargo check --tests --target wasm32-unknown-unknown`.
- [ ] **Step 5: 커밋** — `feat(spa): 비밀번호 변경 화면을 SPA로 옮긴다`

### Task 4: SPA 계정 편집 화면

**Files:**
- Create: `web/src/pages/account_edit.rs`
- Modify: `web/src/pages/mod.rs`, `web/src/app.rs`(`/account/edit`), `web/src/components/icon.rs`(필요 시), `web/locales/{ko,ja}.json`, `web/tests/web.rs`, `AGENTS.md`(대체 경로·지운 클래스·롤백 `#TBD`·NameError 헬퍼 목록에 `edit_user_registration_path`·`account_password_path`, "계정 수정·비밀번호 변경은 `/api/v1/account`가 맡고 아바타는 multipart + `X-CSRF-Token`" 문장)

**Interfaces:**
- Consumes: Task 3의 `api::submit_multipart`, `api::csrf_token`, 기존 `FormError`·`ErrorSummary`·`FieldError`·`has_error`/`aria_invalid`.
- Produces: `pages::account_edit::AccountEditPage`.

- [ ] **Step 1: 실패 테스트(wasm, 접두 `account_edit_`)** — `GET /api/v1/account` 응답으로 폼 채움(name·email·locale 선택값, 아바타 있으면 이미지·삭제 체크박스, 없으면 이니셜·체크박스 없음), 링크(비밀번호 변경 `/account/password`, 프로필 `links.profile`, 블로그 관리 `/account/blog`); 저장 → `PATCH /api/v1/account` 요청에 `X-CSRF-Token`(셸 meta 값) 헤더와 FormData 필드(`user[name]`, `user[email]`, `user[locale]`, 체크 시 `user[remove_avatar]=1`), 200 → `ServerNavigate` `/account/edit`; 422 `fields.email` → 요약 + 필드 오류 + 입력값 유지; 중복 제출 차단; 계정 조회 실패 시 오류 표시(빈 폼으로 저장하지 않음).
- [ ] **Step 2~3** — 컨트롤러가 `wrun.sh account_edit_` 실행.
- [ ] **Step 4: 마무리 검증** — `cargo fmt/clippy/test`, 전체 `bin/rails test`·`bundle exec rspec`, rubocop·srb tc·packwerk, `bin/rake quality`. 실제 아바타 업로드·이메일 변경 메일은 머지 전 사용자 수동 확인.
- [ ] **Step 5: 커밋** — `feat(spa): 계정 편집 화면을 SPA로 옮긴다 (8단계 C)`
