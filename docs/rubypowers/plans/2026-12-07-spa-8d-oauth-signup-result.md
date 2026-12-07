# SPA 8단계 D — OAuth 가입 마무리·연동 결과 화면 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `/account/oauth-signup`과 `/:provider/result`를 Leptos SPA로 옮기고, 남은 계정·인증 Phlex 화면과 이제 아무도 쓰지 않는 컴포넌트를 지운다.

**Architecture:** OAuth 가입 마무리는 `GET/POST /api/v1/auth/oauth_signup`(세션의 `oauth_signup` payload 조회·완료)이 맡고, SPA 셸이 화면을 그린다. 연동 결과는 서버 상태가 없어 셸 + 쿼리(`success`, `channel_name`, `error`)로 SPA가 그린다. 두 경로 모두 `config/routes.rb` SPA 블록으로 옮기고 헬퍼 이름(`new_user_oauth_registration`, `oauth_result`)은 유지한다.

**Tech Stack:** Rails 8 + Devise, rswag, Leptos(web/), wasm-bindgen-test.

**Spec:** `docs/rubypowers/specs/2026-12-07-spa-8-account-auth-design.md` (PR 나누기 4번)

## Global Constraints

- 사용자가 보는 동작(문구, 이동처, 로그인 유지)은 지금과 같다. 문구는 Rails `users.oauth_signup.*`, `oauth.result.*`, `devise.*` 값과 같은 값을 `web/locales/{ko,ja}.json`에 둔다.
- `/:provider/result`는 SPA·Rails 모두 provider를 `slack|discord`로 제한한다(스펙).
- 422 오류 모양은 기존 `AuthJsonResponses#render_auth_validation_failed`(`{error:"validation_failed", messages, fields}`), 성공은 `render_auth_redirect(path, notice, status:)`.
- 쿠키 JSON 쓰기는 기존 auth 컨트롤러처럼 `skip_csrf_for_json_write?`로 CSRF를 면제한다(JSON Content-Type만).
- 모바일(JWT) 계약 불변. 새 엔드포인트는 Bearer로 의미가 없으므로 세션 payload가 없으면 실패할 뿐이다.
- API 응답 모양을 더하면 같은 커밋에서 swagger 재생성(`RAILS_ENV=test bundle exec rails rswag:specs:swaggerize`)과 `SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb`.
- Ruby 명령 prefix: `PGUSER=postgres mise exec --`, 테스트 DB `TEST_DATABASE_URL=postgres://localhost:5432/ra-news_test_static`.
- 서브에이전트는 wasm-pack을 돌리지 않는다(컨트롤러가 돌린다). cargo fmt/clippy/test는 돌린다.
- 작업은 이 워크트리 안에서만 한다.

## Review Focus

1. 세션에 `oauth_signup`이 없는 채로 `/account/oauth-signup`을 열거나(뒤로 가기·새 탭) 완료 뒤 다시 POST — 지금처럼 `/login` + alert `users.oauth_signup.session_missing`.
2. 가입 완료 사용자가 미확인 상태(`active_for_authentication?` false) — `/login`으로, notice `devise.registrations.signed_up_but_unconfirmed`, 세션 로그인 없음.
3. username 중복·형식 오류 422 뒤 SPA가 입력값을 지키고 오류를 필드에 붙인다.
4. `/foo/result`(slack·discord 외) — Rails 404, SPA 클라이언트 라우팅도 프로필 화면(`/:handle/:tab?`)으로 오인하지 않는다(`/slack/result`·`/discord/result` 정적 Route 필요).
5. `error` 쿼리에 HTML이 들어와도 텍스트로만 그린다(Leptos 기본 이스케이프, 테스트로 고정).

---

### Task 1: OAuth 가입 마무리 API

**Files:**
- Create: `app/controllers/api/v1/auth/oauth_signups_controller.rb`
- Modify: `config/routes.rb` (api/v1/auth 블록)
- Test: `spec/requests/api/v1/auth/oauth_signup_spec.rb` (rswag), `swagger/v1/swagger.yaml`, `web/contract/`(계약 fixture spec에 GET 응답 추가)

**Interfaces:**
- Produces:
  - `GET /api/v1/auth/oauth_signup` → 200 `{ provider, name, email, username }`(`username`은 `OauthAccounts::Callbacks.suggest_username(name:, email:)`), 세션 없음 → 404 `{ error: "session_missing", message: <users.oauth_signup.session_missing> }`.
  - `POST /api/v1/auth/oauth_signup` body `{ user: { username } }` → 성공 201 `render_auth_redirect`: 활성이면 `sign_in` 후 `"/"` + `devise.omniauth_callbacks.success`(kind: provider.humanize), 미활성이면 `"/login"` + `devise.registrations.signed_up_but_unconfirmed`. 실패 422 `validation_failed`. 세션 없음 → 404 위와 같음.
  - 헬퍼 이름: `api_v1_auth_oauth_signup_path`.

- [ ] **Step 1: rswag spec 작성** — 위 4가지 응답(GET 200/404, POST 201 활성·미활성, 422 중복 username, 404) + 성공 뒤 `session[:oauth_signup]`이 비워짐, 활성 가입은 이후 `GET /api/v1/account`가 200. 세션 payload는 실제 OmniAuth 콜백(`OmniAuth.config.test_mode` mock, 기존 `test/controllers/users/omniauth_callbacks_controller_test.rb` 방식 참고)으로 만든다.
- [ ] **Step 2: 실패 확인** — `bundle exec rspec spec/requests/api/v1/auth/oauth_signup_spec.rb` → routing error로 FAIL.
- [ ] **Step 3: 구현** — `Users::OauthRegistrationsController`의 `create` 로직(`OauthAccounts::Registration.register_user`, `safe_locale`, `safe_signup_host`)을 옮긴다. `include AuthJsonResponses`, `ApplicationController`(또는 auth 컨트롤러들의 공통 base) 관례를 따른다. 컨트롤러 이름은 단수 resource(`resource :oauth_signup, only: %i[show create]`).
- [ ] **Step 4: 통과 확인 + swagger·contract 재생성.**
- [ ] **Step 5: Commit** `feat(api): OAuth 가입 마무리 API를 더한다`

### Task 2: 셸 전환과 Rails 화면 삭제

**Files:**
- Modify: `config/routes.rb` (devise_scope의 `account/oauth-signup` 두 줄 삭제, `:provider/result`를 SPA 블록으로), `app/controllers/spa_controller.rb`, `app/controllers/concerns/spa_meta.rb`, `app/controllers/oauth_controller.rb`, `AGENTS.md`
- Delete: `app/controllers/users/oauth_registrations_controller.rb`, `app/views/users/oauth_signup.rb`, `app/views/oauth/result.rb`, 관련 RBI, 관련 테스트, 쓰이지 않게 된 locale 키(`users.oauth_signup.*` 중 `session_missing`·`duplicate_account`는 남김, `oauth.result.*`는 `page_title`·`success_title`·`failure_title`만 셸 title용으로 남김 — ko/en/ja)
- Test: `test/controllers/spa_controller_test.rb`, `test/controllers/oauth_controller_test.rb`

**Interfaces:**
- Produces: 라우트 `get "account/oauth-signup" → spa#show spa_page: "oauth_signup", as: :new_user_oauth_registration`; `get ":provider/result" → spa#show, constraints: { provider: /slack|discord/ }, spa_page: "oauth_result", as: :oauth_result`.

- [ ] **Step 1: 테스트 작성**
  - oauth_signup 셸: 세션 payload 있으면 200 SPA 셸 + title `users.oauth_signup.heading`, `Cache-Control: no-store`; 없으면 `/login` 리다이렉트 + flash alert `users.oauth_signup.session_missing`.
  - oauth_result 셸: `/slack/result?success=true` 200 셸, title = `oauth.result.page_title`(success_title, provider "Slack"); `success=false`면 failure_title; `/foo/result` 404(RoutingError).
  - `OauthController#install` 미지원 provider: `oauth_result_path(provider: "unknown")`은 이제 생성할 수 없다 → **root로 리다이렉트 + alert `oauth.errors.unsupported_provider`**(Ruling: 스펙의 provider 제한 결과, 문구는 같고 보이는 위치만 상단 알림으로 바뀜). 기존 테스트 `test/controllers/oauth_controller_test.rb:72` 수정.
- [ ] **Step 2: 실패 확인.**
- [ ] **Step 3: 구현** — SPA 블록에 라우트, `SpaController`: `before_action :require_oauth_signup_session, if: -> { params[:spa_page] == "oauth_signup" }`, oauth_signup은 no-store(로그인 셸과 같은 head, csrf 불필요). `SpaMeta`: `"oauth_signup" => "users.oauth_signup.heading"`을 TITLE_ONLY_PAGES에, `oauth_result`는 success 쿼리로 title 계산(`when "oauth_result"`). `OauthController#result` 삭제.
- [ ] **Step 4: Rails 레이아웃 테스트 대상 교체** — `oauth_result_path`를 "남은 Rails 레이아웃 화면" 표본으로 쓰던 `test/components/layout_footer_test.rb`, `test/components/layout_nav_bar_test.rb`, `test/integration/render_blocking_assets_test.rb`, `test/controllers/spa_controller_test.rb:700`("description 폴백"), `test/system/design_theme_test.rb`, `test/system/push_notifications_test.rb`를 남는 연합 화면(`followings/new` 또는 `actors/lookup` 등 레이아웃을 쓰는 GET, 필요하면 로그인)으로 옮긴다. 시스템 테스트는 로컬 실행 불가 — 경로만 옮기고 보고서에 명시.
- [ ] **Step 5: 통과 확인** — 위 테스트 + `bundle exec srb tc` + `bin/packwerk check`.
- [ ] **Step 6: AGENTS.md** SPA 경로 목록에 `/account/oauth-signup`, `/:provider/result`(slack·discord) 추가, 지운 클래스(`Views::Users::OauthSignup`, `Users::OauthRegistrationsController`, `Views::Oauth::Result`) 추가, 롤백 PR 번호는 `#TBD`, NameError 헬퍼 목록에 `new_user_oauth_registration_path`·`oauth_result_path` 추가, "OAuth 가입 마무리는 `/api/v1/auth/oauth_signup`" 한 문장.
- [ ] **Step 7: Commit** `feat(spa): OAuth 가입·연동 결과 경로를 SPA 셸로 바꾸고 Rails 화면을 지운다`

### Task 3: SPA OAuth 가입 마무리 화면

**Files:**
- Create: `web/src/pages/oauth_signup.rs`
- Modify: `web/src/pages/mod.rs`, `web/src/app.rs`(Route `/account/oauth-signup`; `is_spa_path`에는 넣지 않는다 — 세션 검사는 셸이 하므로 항상 전체 로드), `web/src/api.rs`(필요 시 타입), `web/locales/{ko,ja}.json`
- Test: `web/tests/web.rs` (prefix `oauth_signup_`)

**Interfaces:**
- Consumes: Task 1 API. 기존 `api::submit_form`, `FormSubmit`, `FormError`, `ErrorSummary`, `FieldError`, `INPUT`/`INPUT_INVALID` — 구조는 `web/src/pages/signup.rs`를 따른다.

- [ ] **Step 1: wasm 테스트 작성** — 로드 성공 시 heading·subtitle, name·email readonly 값, username 기본값 = 제안값; 제출 201이면 `redirect_to`로 전체 이동(기존 signup 테스트의 이동 가로채기 방식); 422면 username 필드 오류 + 입력값 유지; GET 404면 폼 없이 `session_missing` 문구와 `/login` 링크.
- [ ] **Step 2: 구현** — Phlex `Views::Users::OauthSignup`의 구성·순서(제목, 부제, name, email, username, 제출)를 따른다. 토큰·접근성은 DESIGN.md.
- [ ] **Step 3: cargo fmt/clippy/test 통과, 컨트롤러에 wasm 실행 요청(필터 `oauth_signup_`).**
- [ ] **Step 4: Commit** `feat(spa): OAuth 가입 마무리 화면을 SPA로 옮긴다`

### Task 4: SPA 연동 결과 화면

**Files:**
- Create: `web/src/pages/oauth_result.rs`
- Modify: `web/src/pages/mod.rs`, `web/src/app.rs`(정적 Route `/slack/result`, `/discord/result` — `/:handle/:tab?`보다 먼저 매칭돼야 한다; `is_spa_path`에는 넣지 않는다), `web/locales/{ko,ja}.json`, 필요하면 `web/src/components/icon.rs`(CheckCircle/XCircle)
- Test: `web/tests/web.rs` (prefix `oauth_result_`)

- [ ] **Step 1: wasm 테스트 작성** — success=true + channel_name(slack → workspace, discord → server 문구), success=true 채널 없음(provider_connected), 알림 안내 카드는 성공 때만; success=false + error 표시, `error`에 `<b>x</b>`를 넣으면 텍스트 그대로(요소 없음); 홈 링크.
- [ ] **Step 2: 구현** — Phlex `Views::Oauth::Result`의 카드 구성·순서를 따른다. document title은 셸이 정하므로 건드리지 않는다(다른 페이지 관례가 있으면 따른다).
- [ ] **Step 3: cargo 검사 통과, 컨트롤러에 wasm 요청(`oauth_result_`).**
- [ ] **Step 4: Commit** `feat(spa): Slack·Discord 연동 결과 화면을 SPA로 옮긴다`

### Task 5: 쓰지 않는 컴포넌트 정리

**Files:**
- Delete: 참조가 없는 `app/components/pagination.rb`, `app/components/login_required.rb`, `app/components/users/user.rb`(+ RBI, 테스트, 그것만 쓰던 locale 키). 삭제 전 `grep -rn` 으로 app·test·spec·config·lib 참조 0건 확인. 남은 Phlex(레이아웃, 연합 화면, 메일러, madmin, spa head)가 쓰는 것은 남긴다.
- Modify: `AGENTS.md` 삭제 클래스 목록.

- [ ] **Step 1: 참조 확인 후 삭제, `bin/rails zeitwerk:check`, `srb tc`, `packwerk check`, 관련 테스트 통과.**
- [ ] **Step 2: Commit** `refactor: 쓰이지 않는 Phlex 컴포넌트를 지운다`
