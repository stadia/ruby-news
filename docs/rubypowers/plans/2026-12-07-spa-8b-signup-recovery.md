# SPA 8단계 B — 가입·비밀번호 재설정·확인 메일 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `/account/signup`, `/passwords/new`, `/passwords/edit`, `/confirmation/new`를 SPA 화면으로 옮기고, 처리를 `/api/v1/auth/*` JSON API로 두고(횟수 제한·`paranoid` 포함), Rails 화면과 HTML 폼 엔드포인트를 지운다.

**Architecture:** 새 API는 PR A의 `Api::V1::Auth::SessionsController`처럼 Devise 컨트롤러를 상속해 Devise 로직을 재사용하고 응답만 JSON으로 바꾼다. 성공 뒤 SPA는 응답의 `redirect_to`로 전체 이동하고, 성공 문구는 API가 세션 flash에 넣어 다음 셸의 `spa-flash` meta로 보인다(지금 Rails flash와 같은 문구·같은 자리 — 사용자에게 보이는 동작이 같고 문구를 SPA에 복제하지 않는다). 검증 실패(422)는 서버가 번역한 메시지를 필드별로 내린다. 화면 경로는 SPA 셸, 메일 링크의 확인 처리(`GET /confirmation`)는 Rails에 남는다.

**Tech Stack:** Rails 8.1, Devise(paranoid), Rails 8 `rate_limit`, rswag, Minitest/RSpec, Leptos 0.9-rc1 CSR, gloo-net, wasm-bindgen-test.

**Spec:** `docs/rubypowers/specs/2026-12-07-spa-8-account-auth-design.md` (PR 2 범위). PR 1은 #1294로 머지됨.

## Global Constraints

- `config.paranoid = true`(사용자 결정). 재설정·확인 메일 요청은 이메일 존재 여부와 관계없이 같은 200 응답과 같은 문구(`devise.passwords.send_paranoid_instructions`, `devise.confirmations.send_paranoid_instructions`)를 낸다.
- 횟수 제한(초과 시 429 `{error:"rate_limited", message: I18n.t("auth.rate_limited")}`, 새 키 ko "요청이 너무 많습니다. 잠시 후 다시 시도해 주세요." + ja·en): 가입 — CF IP 10회/1시간, remote_ip 300회/15분. 재설정 메일 요청·확인 메일 재전송 — 이메일(strip·downcase) 5회/1시간, CF IP 20회/1시간, remote_ip 300회/15분. 새 비밀번호 설정 — CF IP 20회/1시간, remote_ip 300회/15분. 로그인(PR A)의 한도·문구는 바꾸지 않는다. CF IP 키는 `CF-Connecting-IP` 헤더 → 없으면 `remote_ip`(PR A와 같은 규칙).
- 성공 응답은 `200 {redirect_to: String}`(가입 성공은 201)이고 문구는 `flash[:notice]`로 세션에 넣는다. JSON은 Devise의 flashing format이 아니라 `set_flash_message!`가 아무것도 하지 않으므로 `flash[:notice] = I18n.t(...)`로 직접 넣는다. 이동처는 지금 Rails와 같다: 가입 → `/`(문구 `devise.registrations.signed_up` 또는 `signed_up_but_unconfirmed`), 재설정 메일 → `/login`, 새 비밀번호 → `/`(Devise 기본대로 로그인됨, `devise.passwords.updated`), 확인 메일 재전송 → `/`.
- 검증 실패 422 `{error:"validation_failed", messages: [full_message…], fields: {<attr>: [message…]}}` — 기존 `validation_failed` 모양에 `fields`만 더한다. 필드 키는 모델 속성 이름(`username`, `email`, `name`, `password`, `password_confirmation`, `reset_password_token`).
- 가입은 지금처럼 `signup_host`(`User::SUPPORTED_SIGNUP_HOSTS` 검사)와 `locale ||= I18n.locale.to_s`를 서버가 정한다. 허용 파라미터 `username email name password password_confirmation`.
- 화면 마크업·클래스는 지울 Phlex와 같다: 가입 = `Views::Users::New` + `Components::Users::Form`(새 사용자 분기: Card, Header(이니셜 "U", `users.form.sign_up_heading`, `users.form.new_beginning`), ErrorMessages, NewFields, PasswordFields, Actions의 제출 버튼+ArrowLongRight). 재설정 요청·새 비밀번호·확인 재전송 = 각 `app/views/{passwords/new,passwords/edit,confirmations/new}.rb`. 입력 속성(`required`, `autofocus`, `autocomplete`, `maxlength=72`, placeholder)도 같다. 단 DESIGN.md 44px 터치 영역은 지킨다(PR A와 같은 원칙). `/passwords/new`는 `?email=`을 미리 채운다.
- 오류 표시: 요약 상자(가입·확인 재전송에 있던 `#error_explanation` 모양)와 필드 아래 메시지(가입). 재설정 요청·새 비밀번호 화면은 지금 오류를 보이지 않지만(Phlex에 없음) SPA는 같은 요약 상자를 보인다 — 오류를 숨기던 결함을 고치는 것이다(내 결정).
- 로그인 상태로 `/account/signup`·`/passwords/new`·`/passwords/edit`에 오면 `/`로(Devise `require_no_authentication`과 같음). `/confirmation/new`는 로그인 상태도 연다(지금과 같음). `/passwords/edit`에 토큰이 없으면 `/login` + alert `devise.passwords.no_token`(Devise `assert_reset_token_passed`와 같음).
- 메일의 확인 링크 `GET /confirmation?confirmation_token=`은 Rails에 남는다. 토큰이 잘못되면 지금은 422로 Rails 화면을 그리지만, 그 화면을 지우므로 `/confirmation/new`로 리다이렉트 + alert(`resource.errors.full_messages.to_sentence`)로 바꾼다(설계 결정).
- 아이콘은 SPA 기존 `components/icon.rs` 방식. 없는 Hero outline 아이콘(ExclamationCircle, ArrowLongRight)은 Heroicons outline path를 그대로 추가한다.
- SPA 문구는 `web/locales/{ko,ja}.json`에 Rails 런타임 번역값 그대로(`bin/rails runner`로 확인). 로그인 화면의 회원가입·비밀번호 찾기·확인 메일 링크는 `rel="external"`을 유지한다(셸이 로그인 상태 리다이렉트·토큰 검사를 맡으므로).
- Ruby 명령 접두 `PGUSER=postgres mise exec -- `, 테스트 DB `TEST_DATABASE_URL=postgres://localhost:5432/ra-news_test_static`. API 모양을 바꾸면 swaggerize와 `SPA_CONTRACT_WRITE=1 …spa_contract_fixtures_spec.rb`(새 fixture와 의도한 변경만 남긴다). rate limit 테스트는 `Rails.cache.increment`를 `MemoryStore`로 돌린다(PR A sessions_spec 방식).
- 커밋 트레일러: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` / `Claude-Session: https://claude.ai/code/session_013Hry69o1KGiptQe6BvLFdm`.

## Review Focus

1. 계정 존재 여부 노출 — 없는 이메일과 있는 이메일의 재설정·확인 요청이 상태 코드·본문·flash까지 같다(Task 1).
2. 잘못되거나 만료된 재설정 토큰 — 422 `fields.reset_password_token`, 비밀번호 불변, 로그인 안 됨(Task 1). 화면은 요약 상자로 보인다(Task 3).
3. 메일 링크 흐름 — 재설정 메일의 링크가 `/passwords/edit?reset_password_token=`(SPA 셸)로, 확인 메일 링크가 `GET /confirmation?confirmation_token=`(Rails)로 그대로 풀린다(Task 2 메일러 테스트).
4. 셸이 Rails 레이아웃을 기대하던 테스트·화면이 남지 않는다 — `layout_footer_test`, `render_blocking_assets_test`, `design_theme_test`가 아직 Rails인 화면으로 옮겨 간다(Task 2).
5. 가입 중복 제출·한도 초과 — 버튼 비활성, 429 문구 표시(Task 4).

---

### Task 1: 가입·재설정·확인 API

**Files:**
- Create: `app/controllers/concerns/auth_rate_limiting.rb`, `app/controllers/api/v1/auth/registrations_controller.rb`, `app/controllers/api/v1/auth/passwords_controller.rb`, `app/controllers/api/v1/auth/confirmations_controller.rb`, `spec/requests/api/v1/auth/{registrations,passwords,confirmations}_spec.rb`, `web/contract/auth_validation_failed.json`(가입 422 fixture)
- Modify: `app/controllers/api/v1/auth/sessions_controller.rb`(키 메서드를 concern으로 옮긴다, 동작 불변), `config/routes.rb`(api/v1/auth의 `devise_scope :user` 안: `post :signup, to: "registrations#create"`, `post :password, to: "passwords#create"`, `put :password, to: "passwords#update"`, `post :confirmation, to: "confirmations#create"`), `config/initializers/devise.rb`(`paranoid = true`), `config/locales/{ko,ja,en}.yml`(`auth.rate_limited`), `swagger/v1/swagger.yaml`, `spec/requests/spa_contract_fixtures_spec.rb`

**Interfaces:**
- Produces:
  - `AuthRateLimiting`(concern): `auth_email_key -> String`(params[:user][:email] strip·downcase), `auth_client_ip_key -> String`, `auth_remote_ip_key -> String`, `render_auth_rate_limited -> void`(429 `auth.rate_limited`). `SessionsController`는 키 메서드만 공유하고 로그인 문구(`sessions.rate_limited`)는 그대로.
  - `POST /api/v1/auth/signup` body `{user:{username,email,name,password,password_confirmation}}` → 201 `{redirect_to:"/"}` + flash; 422 `validation_failed`(+`fields`).
  - `POST /api/v1/auth/password` body `{user:{email}}` → 200 `{redirect_to:"/login"}` + flash `send_paranoid_instructions`.
  - `PUT /api/v1/auth/password` body `{user:{reset_password_token,password,password_confirmation}}` → 200 `{redirect_to:"/"}` + flash `devise.passwords.updated`, 세션 로그인; 422 `validation_failed`.
  - `POST /api/v1/auth/confirmation` body `{user:{email}}` → 200 `{redirect_to:"/"}` + flash `send_paranoid_instructions`.
  - 공통: JSON 요청은 기존 `skip_csrf_for_json_write?`로 CSRF 면제(create만 해당 — `update`(PUT)도 면제되는지 확인하고 아니면 같은 술어를 이 컨트롤러에서 update까지 넓힌다), `Cache-Control: no-store`.

- [ ] **Step 1: 실패 테스트(rswag)**
  - signup: 201 + `User` 1 증가, `signup_host`·`locale` 설정, 미확인 사용자면 세션 로그인 안 됨(`get api_v1_account_path` 401) + `flash[:notice] == I18n.t("devise.registrations.signed_up_but_unconfirmed")`; 중복 username → 422 `fields.username` 비어 있지 않음, `messages`에 full message; 비밀번호 불일치 → `fields.password_confirmation`; 11번째(같은 CF IP) 429 `auth.rate_limited`.
  - password create: 있는 이메일·없는 이메일 모두 200 `{redirect_to:"/login"}`, 같은 flash, 메일 발송은 있는 이메일만(`ActionMailer::Base.deliveries` 1 vs 0); 같은 이메일 6번째 429.
  - password update: `user.send_reset_password_instructions`의 raw 토큰으로 200, 새 비밀번호로 로그인 가능, 이어서 `get api_v1_account_path` 200; 잘못된 토큰 422 `fields.reset_password_token`, 비밀번호 불변; 짧은 비밀번호 422 `fields.password`.
  - confirmation create: 미확인 사용자·없는 이메일 모두 200 같은 본문·flash; 같은 이메일 6번째 429.
  - 로그인 스펙(`sessions_spec.rb`) 전체가 그대로 통과(concern 이동 회귀 없음).
- [ ] **Step 2: 실패 확인** — `… bundle exec rspec spec/requests/api/v1/auth` Expected: 새 예제 FAIL.
- [ ] **Step 3: 구현** — 각 컨트롤러는 `Devise::RegistrationsController`/`PasswordsController`/`ConfirmationsController`를 상속, `respond_to :json`, `create`/`update`를 Devise 모델 메서드(`build_resource`+`save`, `send_reset_password_instructions`, `reset_password_by_token`, `send_confirmation_instructions`)로 직접 짜고 위 응답을 렌더한다. 가입 성공이 `active_for_authentication?`이면 `sign_up`으로 세션 로그인. 새 비밀번호 성공 시 `sign_in`(Devise `sign_in_after_reset_password` 기본 true와 같음). 422 렌더는 `{error:, messages: errors.full_messages, fields: errors.to_hash}`. `paranoid = true`.
- [ ] **Step 4: 통과 확인** — 같은 rspec + `bin/rails test test/controllers/csrf_protection_test.rb` PASS.
- [ ] **Step 5: 계약** — swaggerize, `auth_validation_failed.json`(가입 422) fixture 생성.
- [ ] **Step 6: 커밋** — `feat(auth): 가입·비밀번호 재설정·확인 메일 API를 더하고 paranoid와 횟수 제한을 켠다`

### Task 2: 라우트·셸 전환과 Rails 화면 제거

**Files:**
- Modify: `config/routes.rb`, `app/controllers/spa_controller.rb`, `app/controllers/concerns/spa_meta.rb`, `app/controllers/users/registrations_controller.rb`, `app/controllers/users/confirmations_controller.rb`, `app/components/users/form.rb`(새 사용자 분기 제거), `test/controllers/spa_controller_test.rb`, `test/controllers/confirmations_controller_test.rb`, `test/mailers/devise_mailer_test.rb`(재설정 메일 링크 단언 추가), `test/components/layout_footer_test.rb`, `test/integration/render_blocking_assets_test.rb`, `test/system/design_theme_test.rb`, `spec/requests/api/v1/meta_spec.rb`, 그 밖에 지운 경로의 HTML을 기대하는 테스트
- Delete: `app/views/users/new.rb`, `app/views/passwords/{new,edit}.rb`, `app/views/confirmations/new.rb`, `app/controllers/users/passwords_controller.rb`, `app/components/users/form/{new_fields,password_fields}.rb`, `test/controllers/passwords_controller_test.rb`, 쓰이지 않게 된 Rails 로케일 키(`i18n-tasks unused`로 확인; SPA가 쓸 값은 보고서에 남긴다)

**Interfaces:**
- Consumes: Task 1 API.
- Produces(라우트):
  - `devise_for … skip: [:sessions, :registrations, :passwords, :confirmations]`.
  - `devise_scope :user`에 남는 Rails 처리: `get "account/edit", to: "users/registrations#edit", as: :edit_user_registration`, `match "account", to: "users/registrations#update", via: %i[patch put], as: :user_registration`, `delete "account", to: "users/registrations#destroy"`, 기존 `account/password`·`account/oauth-signup`, `get "confirmation", to: "users/confirmations#show", as: :user_confirmation`.
  - SPA 블록: `get "account/signup" … spa_page: "signup", as: :new_user_registration`, `get "passwords/new" … "password_new", as: :new_user_password`, `get "passwords/edit" … "password_edit", as: :edit_user_password`, `get "confirmation/new" … "confirmation_new", as: :new_user_confirmation`(모두 `format: false`). 헬퍼 이름을 유지해 Devise 메일러(`edit_user_password_url(reset_password_token:)`)·확인 메일·기존 링크가 그대로 동작한다.
  - 셸 제목(`TITLE_ONLY_PAGES`): signup → `users.new.title`, password_new → `passwords.new.heading`, password_edit → `passwords.edit.heading`, confirmation_new → `devise.confirmations.new.title`.
  - 셸 가드: signup·password_new·password_edit는 로그인 상태면 `/`로. password_edit는 `reset_password_token`이 비면 `new_user_session_path` + alert `devise.passwords.no_token`. 이 셸들은 공개 캐시 안 함.
  - `Users::ConfirmationsController`는 `show`만 남기고, 잘못된 토큰은 `redirect_to new_user_confirmation_path, alert: resource.errors.full_messages.to_sentence`. 이미 확인된 경우는 지금 동작 그대로.
  - `Users::RegistrationsController`에서 `new`·`create`·`sign_up_params`·`safe_signup_host`·`after_*sign_up_path_for` 제거(가입은 Task 1 API).

- [ ] **Step 1: 실패 테스트** — `spa_controller_test.rb`: 네 경로가 200 셸 + 제목; 로그인 상태 signup·passwords/new·passwords/edit → `/`, confirmation/new는 200; `passwords/edit` 토큰 없음 → `/login` + alert; `POST /account`·`POST /passwords`·`PUT /passwords`·`POST /confirmation` → 라우트 없음(404). `confirmations_controller_test.rb`: 잘못된 토큰 → `/confirmation/new` 리다이렉트 + alert, 올바른 토큰 → 지금과 같은 이동. `devise_mailer_test.rb`: 재설정 메일 본문에 `/passwords/edit?reset_password_token=` 링크. `meta_spec.rb`: 네 경로 제목. 계정 편집(`/account/edit` GET, `PUT /account`)은 그대로 동작(기존 registrations 테스트 유지).
- [ ] **Step 2: 실패 확인** — `… bin/rails test test/controllers test/mailers` FAIL.
- [ ] **Step 3: 구현** — 위 Interfaces. `layout_footer_test`·`render_blocking_assets_test`·`design_theme_test`의 `new_user_registration_path`·`new_user_password_path`는 아직 Rails 레이아웃인 화면으로 옮긴다: 비로그인은 `oauth_result_path(provider: "slack", success: "true")`, 로그인 필요 예제는 `sign_in` 후 `edit_user_registration_path`(둘 다 PR C·D에서 다시 옮겨야 함을 테스트 주석에 남긴다).
- [ ] **Step 4: 통과 확인** — `bin/rails test`(시스템 제외), `bundle exec rspec spec/requests`, `bin/rails zeitwerk:check`, `bundle exec srb tc`, `bin/packwerk check` PASS.
- [ ] **Step 5: 커밋** — `feat(spa): 가입·재설정·확인 화면 경로를 SPA 셸로 바꾸고 Rails 화면을 지운다`

### Task 3: SPA 폼 오류 처리와 재설정·확인 화면

**Files:**
- Create: `web/src/pages/password_new.rs`, `web/src/pages/password_edit.rs`, `web/src/pages/confirmation_new.rs`, `web/src/components/form_errors.rs`
- Modify: `web/src/api.rs`, `web/src/types.rs`, `web/src/pages/mod.rs`, `web/src/components/mod.rs`, `web/src/app.rs`(라우트 `/passwords/new`, `/passwords/edit`, `/confirmation/new` — `/:handle/:tab?`보다 앞), `web/locales/{ko,ja}.json`, `web/tests/web.rs`, `web/tests/contract.rs`

**Interfaces:**
- Produces:
  - `types::FormRedirect { redirect_to: String }`, `types::FieldErrors`(= `BTreeMap<String, Vec<String>>`).
  - `api::submit_form(api_base: &str, method: Method, path: &str, body: &impl Serialize) -> Result<FormRedirect, FormError>`, `enum FormError { Invalid { messages: Vec<String>, fields: FieldErrors }, RateLimited(String), Failed(ApiError) }`. 422 본문에서 `messages`·`fields`(없으면 빈 값)를 읽는다(`ApiError` 공용 경로는 쓰지 않는다 — 기존 `Invalid` 소비처를 건드리지 않게). 순수 해석 함수 `FormError::from_response(status, body)`를 두고 호스트 테스트한다.
  - `components::form_errors::ErrorSummary(messages)` — 기존 `#error_explanation` 모양(ExclamationCircle + `errors.messages.form_errors` 개수 문구 + 목록). 메시지가 없으면 그리지 않는다.
  - 성공 시 `api::assign_location(&redirect_to, server)`. 429·네트워크 오류는 `Flash::replace`(alert)로 상단 알림(문구: 429는 서버 `message`, 그 밖은 `sessions.new.failed`와 같은 키를 재사용하지 말고 새 키 `forms.failed` "요청을 처리하지 못했습니다. 잠시 후 다시 시도해 주세요.").

- [ ] **Step 1: 실패 테스트(wasm, 공통 접두 `recovery_`)**
  - `recovery_password_new_renders_and_prefills_email`: `/passwords/new?email=a%40b.c` → h1 `passwords.new.heading`, 이메일 입력값 `a@b.c`, 제출 버튼 문구.
  - `recovery_password_new_submits_and_navigates`: `"POST /api/v1/auth/password"` 200 `{"redirect_to":"/login"}` → 본문 `{"user":{"email":"a@b.c"}}`, `ServerNavigate` = `/login`.
  - `recovery_password_edit_sends_token_from_query`: `/passwords/edit?reset_password_token=tok` → 제출 본문에 `"reset_password_token":"tok"`, 200 → `/`.
  - `recovery_password_edit_shows_invalid_token_summary`: 422 `{"error":"validation_failed","messages":["토큰이 잘못됨"],"fields":{"reset_password_token":["잘못됨"]}}` → 요약 상자에 "토큰이 잘못됨", 입력값 유지.
  - `recovery_confirmation_new_submits`: `"POST /api/v1/auth/confirmation"` 200 → `/`; 429 `{"error":"rate_limited","message":"잠시 후"}` → 알림 "잠시 후".
  - `recovery_submit_disables_button_while_pending`: `hold_fetch` 중 버튼 disabled, 두 번 제출해도 요청 1번.
  - 호스트: `FormError::from_response` — 422 `fields` 없음 → 빈 map, 429 `message` 없음 → `Failed(Status)`, 500 → `Failed`.
  - `web/tests/contract.rs`: `auth_validation_failed.json`이 `FormError::from_response(422, …)`에서 `Invalid`로 해석되고 `fields`가 비어 있지 않다.
- [ ] **Step 2: 실패 확인** — 컨트롤러가 `wrun.sh recovery_` 실행(구현자는 `cargo check --tests --target wasm32-unknown-unknown`까지).
- [ ] **Step 3: 구현** — Global Constraints의 마크업·문구.
- [ ] **Step 4: 통과 확인** — `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test` PASS(wasm은 컨트롤러).
- [ ] **Step 5: 커밋** — `feat(spa): 비밀번호 재설정·확인 메일 화면을 SPA로 옮긴다`

### Task 4: SPA 가입 화면

**Files:**
- Create: `web/src/pages/signup.rs`
- Modify: `web/src/pages/mod.rs`, `web/src/app.rs`(`/account/signup` — `/account/blog`와 함께, `/:handle/:tab?`보다 앞), `web/src/components/icon.rs`(ArrowLongRight 등 필요 시), `web/locales/{ko,ja}.json`, `web/tests/web.rs`, `AGENTS.md`(SPA 대체 경로 목록에 네 경로, 롤백 PR 자리 `#TBD`, 가입·재설정·확인은 `/api/v1/auth`가 맡고 확인 링크 처리만 Rails에 남는다는 문장)

**Interfaces:**
- Consumes: Task 3의 `api::submit_form`, `FormError`, `ErrorSummary`, `FormRedirect`.
- Produces: `pages::signup::SignupPage`.

- [ ] **Step 1: 실패 테스트(wasm, 접두 `signup_`)**
  - `signup_page_renders_form`: h1 `users.new.heading` + 부제, 카드 헤더(이니셜 "U", `users.form.sign_up_heading`, `users.form.new_beginning`), username(`autocomplete=username`, `required`, placeholder)·email(`autocomplete=email`, `required`)·name(라벨 `users.form.optional_name_label`)·password·password_confirmation(`autocomplete=new-password`) 입력, 제출 버튼 `users.form.sign_up_submit`.
  - `signup_success_navigates_home`: 201 `{"redirect_to":"/"}` → 요청 본문 `{"user":{"username":…,"email":…,"name":…,"password":…,"password_confirmation":…}}`, `ServerNavigate` = `/`.
  - `signup_shows_field_errors`: 422 `fields.username=["이미 사용 중"]`, `messages=["사용자명 이미 사용 중"]` → 요약 상자 + username 아래 "이미 사용 중", username 입력에 오류 테두리 클래스(`border-danger-text`), 입력값 유지, 비밀번호 두 칸은 비운다(지금 Rails `clean_up_passwords`와 같음).
  - `signup_rate_limited_shows_message`: 429 → 상단 알림.
  - `signup_submit_disables_button_while_pending`.
- [ ] **Step 2: 실패 확인** — 컨트롤러가 `wrun.sh signup_` 실행.
- [ ] **Step 3: 구현** — Global Constraints의 마크업(입력 클래스는 `Components::Users::Form::InputStyling`의 값, 오류 시 오류 클래스).
- [ ] **Step 4: 마무리 검증** — `cargo fmt/clippy/test`, `bin/rails test`, `bundle exec rspec`, `bundle exec rubocop`, `bundle exec srb tc`, `bin/packwerk check`, `bin/rake quality`(4/4, 수치 기록). 실제 메일(재설정·확인) 흐름은 머지 전 사용자 수동 확인.
- [ ] **Step 5: 커밋** — `feat(spa): 가입 화면을 SPA로 옮긴다 (8단계 B)`
