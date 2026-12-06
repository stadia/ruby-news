# SPA 6단계 — 정적 페이지 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `/about`, `/privacy-policy`, `/terms`를 Leptos SPA 화면으로 옮기고 해당 Phlex 뷰를 지운다.

**Architecture:** Rails는 세 경로에 SPA 셸(`SpaController#show`)을 주고 `SpaMeta`가 제목·description을 채운다. SPA는 `AppRoutes`에 정적 Route 3개를 두고, 문구는 `web/locales/{ko,ja}.json`(양쪽 같은 한국어)에서 읽어 `DocSection` 대응 컴포넌트로 그린다.

**Tech Stack:** Rails 8.1, Minitest, Leptos 0.9-rc1 CSR, wasm-bindgen-test.

**Spec:** `docs/rubypowers/specs/2026-12-06-spa-6-static-pages-design.md`

## Global Constraints

- 본문 문구는 현재 `app/views/home/{about,privacy_policy,terms}.rb`와 글자 단위로 같아야 한다(문구 수정 금지).
- 문구는 `web/locales/ko.json`·`ja.json` 양쪽에 **같은 한국어**로 넣는다. `i18n.rs`의 `ko_and_ja_have_the_same_keys`가 계속 통과해야 한다.
- `inner_html` 금지. 문단 중간 `strong`은 앞/굵게/뒤 키로 나눈다.
- 마크업 클래스는 Phlex 그대로: 컨테이너 `max-w-3xl mx-auto space-y-10`, 머리글 `header.border-b border-border-strong pb-8`, h1 `font-bold text-content mb-3`(RubyUI::Heading level 1과 같은 크기 클래스는 기존 SPA h1 관례를 따른다), DocSection `section.space-y-4` + h2 `font-semibold text-accent-text mb-3`, 본문 `text-content-secondary leading-relaxed`, strong `text-content`, 링크 `text-link hover:text-link-hover hover:underline`.
- 링크 속성 유지: Mastodon `href="https://ruby.social/@news_kr" rel="me" target="_blank"`, X `href="https://x.com/rubynewskr" target="_blank" rel="noopener noreferrer"`.
- 셸 메타(정확한 값):
  - about: title `소개 | Ruby-News`, description `Ruby-News는 Ruby·Rails 생태계 소식을 AI 보조 번역으로 매일 한국어로 제공하는 기술 뉴스 집약 서비스입니다.`
  - privacy_policy: title `개인정보처리방침 | Ruby-News`, description `Ruby-News 개인정보처리방침 — 수집하는 개인정보의 항목, 이용 목적, 보유 기간 등을 안내합니다.`
  - terms: title `서비스 약관 | Ruby-News`, description `Ruby-News 서비스 이용약관 — 서비스 이용 조건 및 회원의 권리와 의무를 안내합니다.`
- 경로 이름 `about_path`·`privacy_policy_path`·`terms_path` 유지. `spa_page` 값은 `about`/`privacy_policy`/`terms`.
- 커밋 트레일러: `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>` / `Claude-Session: https://claude.ai/code/session_013Hry69o1KGiptQe6BvLFdm`.
- Ruby 명령은 `PGUSER=postgres mise exec -- ` 접두.

## Review Focus

1. `/about`이 `/:handle/:tab?`(프로필 Route)에 잡혀 프로필/404가 뜨는 것 — 정적 Route가 이겨야 한다(Task 1 테스트가 `render_app("/about")`로 고정).
2. 다른 화면에서 푸터의 이용약관 링크를 누르면 SPA 안에서 이동해야 한다(`is_spa_path("/terms")` 참, Task 1).
3. 일본어 로케일 사용자에게 키 이름이 그대로 보이는 것 — ja.json 누락(Task 1·2의 키 일치 테스트).
4. 셸 제목이 SPA 내 이동 뒤 meta API로 갱신될 때도 같은 제목이어야 한다(`spa_meta_for`가 셸과 meta API에 공용, Task 3 테스트는 셸로 고정).
5. 비로그인 응답이 공개 캐시되지만 로그인 응답은 캐시되지 않아야 한다(`cacheable_page!`가 이미 처리, Task 3에서 Cache-Control 확인).

---

### Task 1: DocSection 컴포넌트, 소개 페이지, SPA 라우팅

**Files:**
- Create: `web/src/components/doc_section.rs`, `web/src/pages/static_docs.rs`
- Modify: `web/src/components/mod.rs`, `web/src/pages/mod.rs`, `web/src/app.rs`(Route 추가, `is_spa_path`, 그 테스트의 `/about` 기대값), `web/locales/ko.json`, `web/locales/ja.json`
- Test: `web/tests/web.rs`

**Interfaces:**
- Produces: `#[component] pub fn DocSection(title: String, children: Children) -> impl IntoView`; `pages::static_docs::{AboutPage}`(Task 2가 같은 파일에 `PrivacyPolicyPage`, `TermsPage` 추가); 키 접두 `docs.about.*`.

- [ ] **Step 1: 실패 테스트** — `web/tests/web.rs`에 `about_page_renders_from_app_routes`: `render_app("/about")` 후 `h1` 텍스트 `Ruby-News 소개`, `section h2` 첫 텍스트 `서비스 소개`, `strong` 텍스트 `AI 보조 번역`, `a[rel=me]`의 href `https://ruby.social/@news_kr`와 target `_blank`, `a[href="https://x.com/rubynewskr"]`의 rel `noopener noreferrer`. `app.rs` 단위 테스트: `/about`, `/privacy-policy`, `/terms`를 SPA 목록으로 옮기고 비SPA 목록에서 `/about` 제거.
- [ ] **Step 2: 실패 확인** — `cargo test --manifest-path web/Cargo.toml` (is_spa_path 테스트 FAIL).
- [ ] **Step 3: 구현** — `is_spa_path`에 `["", "about" | "privacy-policy" | "terms"] => true`; `AppRoutes`에서 `/:handle/:tab?`보다 앞에 `<Route path=path!("/about") view=AboutPage />`(Task 2 Route는 Task 2에서). `AboutPage`는 `about.rb` 구조 그대로, 문구는 `i18n.t("docs.about....")`. ko·ja.json에 같은 한국어.
- [ ] **Step 4: 통과 확인** — `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test` 통과. wasm은 controller가 실행.
- [ ] **Step 5: 커밋** — `feat(spa): 소개 페이지와 정적 문서 단락 컴포넌트를 SPA에 추가한다`

### Task 2: 개인정보처리방침·이용약관 페이지

**Files:**
- Modify: `web/src/pages/static_docs.rs`, `web/src/app.rs`(Route 2개), `web/locales/ko.json`, `web/locales/ja.json`
- Test: `web/tests/web.rs`

**Interfaces:**
- Consumes: Task 1의 `DocSection`, `static_docs` 모듈.
- Produces: `PrivacyPolicyPage`, `TermsPage`; 키 접두 `docs.privacy.*`, `docs.terms.*`.

- [ ] **Step 1: 실패 테스트** — `privacy_policy_page_renders_from_app_routes`: `render_app("/privacy-policy")` → h1 `개인정보처리방침`, 부제 `최종 수정일: 2025년 1월 1일`, h2 9개이고 첫 `1. 총칙`·끝 `9. 방침 변경`, strong 3개(`회원가입 시`, `소셜 로그인(Google·Apple) 시`, `서비스 이용 과정`), `a[rel=me]` 존재. `terms_page_renders_from_app_routes`: `render_app("/terms")` → h1 `서비스 이용약관`, h2 10개이고 첫 `제1조 (목적)`·끝 `제10조 (문의)`, `a[rel=me]` 존재.
- [ ] **Step 2~4:** Task 1과 같은 방식으로 Route 2개(`/privacy-policy`, `/terms`, 프로필 Route보다 앞)와 페이지 구현, cargo 검사 통과.
- [ ] **Step 5: 커밋** — `feat(spa): 개인정보처리방침과 이용약관 페이지를 SPA에 추가한다`

### Task 3: Rails 셸 전환과 Phlex 삭제

**Files:**
- Modify: `config/routes.rb`(SPA 블록에 3줄 추가, 하단 `home#about/privacy_policy/terms` 3줄 삭제), `app/controllers/concerns/spa_meta.rb`, `app/controllers/spa_controller.rb`(캐시 조건), `app/controllers/home_controller.rb`(세 액션 삭제), `config/locales/ko.yml`·`ja.yml`(메타 키 추가), `AGENTS.md`
- Delete: `app/views/home/about.rb`, `privacy_policy.rb`, `terms.rb`, `app/components/home/doc_section.rb`
- Test: `test/controllers/spa_controller_test.rb`(세 테스트 이동), `test/controllers/home_controller_test.rb`(세 테스트 삭제)

**Interfaces:**
- Consumes: Task 1·2의 SPA 화면(셸이 그 경로를 SPA에 넘긴다).

- [ ] **Step 1: 실패 테스트** — `spa_controller_test.rb`에 경로별 테스트: `get about_path` → 200, `assert_select "title", "소개 | Ruby-News"`, `meta[name=description][content=?]`가 Global Constraints 값, about은 `refute_match(/"@type":\s*"WebSite"/, response.body)` 유지. privacy·terms 동일. 비로그인 응답 `Cache-Control`에 `public` 포함, 로그인(`sign_in users(:one)` 등 기존 관례) 응답에는 없음 — 한 경로(about)로 확인.
- [ ] **Step 2: 실패 확인** — `PGUSER=postgres mise exec -- bin/rails test test/controllers/spa_controller_test.rb`.
- [ ] **Step 3: 구현**
  - routes: SPA 블록 `get "about", to: "spa#show", format: false, defaults: { spa_page: "about" }, as: :about` 등 3줄(설명 주석 한 줄).
  - `SpaMeta#spa_meta_for`에 `when "about", "privacy_policy", "terms" then spa_static_meta(action)`. `spa_static_meta`는 `spa_listing_meta`와 같은 Page를 만들되 description만 각 페이지 값. 제목·설명은 `config/locales/ko.yml`·`ja.yml`의 새 키(`home.about.title`/`description` 등, ja.yml에도 같은 한국어)에서 읽는다.
  - `SpaController`: 캐시 대상에 `%w[about privacy_policy terms]` 추가(주석 갱신).
  - `HomeController` 세 액션, 뷰 3개, `Components::Home::DocSection` 삭제. 남는 `home_controller_test` 테스트는 그대로.
  - `AGENTS.md` SPA 절: 경로 목록에 `/about`·`/privacy-policy`·`/terms`, 지운 화면에 `Views::Home::About/PrivacyPolicy/Terms`, 롤백 안내에 "정적 페이지는 #(이 PR)" — PR 번호는 PR 생성 후 채운다(자리표시 `#TBD`).
- [ ] **Step 4: 통과 확인** — `bin/rails test test/controllers/spa_controller_test.rb test/controllers/home_controller_test.rb`, `bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb`, `rubocop` 변경 파일, `srb tc`, `bin/packwerk check`, `bin/rails zeitwerk:check`, `grep -rn "DocSection\|Views::Home::\(About\|Terms\|PrivacyPolicy\)" app test spec` 결과 없음.
- [ ] **Step 5: 커밋** — `feat(spa): 정적 페이지 셸을 SPA로 넘기고 Phlex 뷰를 지운다`
