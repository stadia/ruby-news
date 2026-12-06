# SPA 4단계 묶음 2 — 프로필 공개 탭 구현 계획

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `/@:username`과 공개 탭 `/@:username/{posts,comments,blog,boosts}`를 SPA 셸이 응답하고 SPA가 그리게 하고, 대체된 Rails 공개 탭 코드를 지운다.

**Architecture:** 프로필 카드 API와 탭 목록 API를 `/api/v1/users/:username` 아래에 둔다. 목록은 네 탭 모두 같은 섞인 항목 모양(`{kind, article|post}`)으로 내고, 조회 로직은 함수 모듈 `ProfileActivity`에 모은다. 셸은 기존 `SpaMeta` 패턴에 프로필 meta를 더하고 `fediverse:creator`를 meta 계약에 추가한다. SPA는 프로필 카드를 handle 단위로 한 번만 읽고, 탭과 페이지가 바뀔 때는 목록만 다시 읽는다. 본인 전용 탭(좋아요·팔로워·팔로잉)은 이 묶음에서 Rails에 남는다.

**Tech Stack:** Rails 8.1, Alba serializer, Pagy(offset, limit 15), rswag, Leptos 0.9 CSR(`web/`), wasm-bindgen-test.

**Spec:** `docs/rubypowers/specs/2026-12-06-spa-4-profiles-posts-design.md` (공통, 묶음 2, 라우트·문서, 테스트·검증, Decisions)

**Base:** `feat/spa-posts`(PR #1253) 위에 스택한다. 브랜치 `feat/spa-profiles`, worktree `.worktrees/spa-profiles`.

## Global Constraints

- 화면 구성과 순서는 `Views::Profiles::Show`(+ `Components::Profiles::ActivityTabs`, `Views::Profiles::ActivityList`, `Views::Profiles::BoostList`)를 그대로 옮긴다. 토큰과 접근성만 DESIGN.md를 따른다(44px 터치 영역, `bg-surface-muted` 위 `text-content-muted` 금지, 시맨틱 토큰만).
- 목록 범위·정렬·페이지 크기는 지금 `ProfilesController`와 같다: 글 `posts.standalone.visible` created_at desc, 댓글 `posts.comments.kept` created_at desc, 블로그 `posts.published_blog.kept` published_at desc, 부스트 `Boost.for_actor(actor)` 순서. 페이지 크기는 Pagy 기본 15.
- 부스트 목록은 볼 수 없는 글(`Post.visible`이 아닌 것)과 폐기된 기사(`Article.kept`가 아닌 것)를 거른다. `count`·`pages`는 거르기 전 기준이다.
- `liked`·`boosted`는 보는 사람 기준이다(비로그인은 모두 false). 지금 부스트 탭이 항목을 모두 `boosted: true`로 그리던 것은 고친다.
- 라우트 헬퍼 `user_profile_base`, `user_profile_posts`, `user_profile_comments`, `user_profile_blog`, `user_profile_boosts`, `user_profile`(direct)은 이름을 유지한다(Phlex 화면·메일러·fedipub `profile_url_method: :user_profile_url`이 쓴다).
- 본인 전용 탭 `/@:username/{likes,followers,following}`은 `ProfilesController`에 남고, SPA에서는 전체 이동 링크다.
- SPA 문구는 `web/locales/{ko,ja}.json`에 넣고 값은 `config/locales/{ko,ja}.yml`의 `profiles.*` 값과 같게 한다.
- 셸 응답은 공개 캐시하지 않는다(묶음 1과 같다).
- 함수 모듈은 `app/functions/`에 `class << self`로, 여러 값 반환은 `Data.define`(멤버 타입은 `sorbet/rbi/shims/data_definitions.rbi`).
- Ruby 명령은 `PGUSER=postgres mise exec -- …`. API 응답 모양을 바꾸면 swagger(`RAILS_ENV=test bundle exec rails rswag:specs:swaggerize`)와 계약 fixture(`SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb`)를 다시 만든다.
- 이 머신은 headless Chrome이 뜨지 않는다. wasm 테스트는 `cd web && wasm-pack test --chrome`(대화형)으로 돌리고 데스크톱 Chrome에서 결과를 읽는다. headless 결과는 CI web 잡이 낸다.

## Review Focus

1. **잘못된 page 쿼리**(`?page=abc`, `?page=0`, `?page=99999`): API는 200(범위 밖은 빈 `items`)이고 SPA는 오류 화면이 아니라 빈 목록이나 1페이지를 그린다. → Task 1 요청 스펙, Task 3 `parse_page` 단위 테스트.
2. **username에 점·한글·퍼센트 인코딩이 든 사용자**(`/@ruby.kr`, `/@%ED%95%9C`): 셸·meta·API·SPA 경로 판정이 같은 사용자를 가리킨다. → Task 2 셸 테스트, Task 3 `is_spa_path` 단위 테스트.
3. **actor가 없는 사용자**(fedipub actor 미생성): 프로필은 200, 팔로워·팔로잉 0, `fediverse_handle` null, `fediverse:creator` meta 없음, 부스트 탭은 빈 목록. → Task 1·2 테스트.
4. **본인 전용 탭에서 공개 탭으로 이동**: Rails `ActivityTabs`의 공개 탭 링크가 Turbo frame(`activity-list`) 안에서 SPA 셸을 받아 "Content missing"이 되지 않는다. → Task 2 컴포넌트 테스트.
5. **남이 팔로워 수 링크를 누를 때**: Rails가 `/@u`(이제 SPA 셸)로 리다이렉트하고 "본인만 볼 수 있습니다" 알림이 SPA 상단에 뜬다. → Task 2 셸 테스트(flash가 `spa-flash` meta로 넘어가는지).

---

### Task 1: 프로필 카드 API와 탭 목록 API

**Files:**
- Create: `app/functions/profile_activity.rb`, `app/controllers/api/v1/users_controller.rb`, `app/serializers/profile_serializer.rb`, `spec/requests/api/v1/users_spec.rb`, `test/functions/profile_activity_test.rb`
- Modify: `config/routes.rb`(api/v1 네임스페이스), `spec/requests/spa_contract_fixtures_spec.rb`, `swagger/v1/swagger.yaml`, `sorbet/rbi/shims/data_definitions.rbi`
- Create(생성물): `web/contract/profile.json`, `web/contract/profile_posts.json`, `web/contract/profile_boosts.json`

**Interfaces:**
- Produces:
  - `GET /api/v1/users/:username` → `200 { user: { username, name, avatar_url (string|null), followers_count, following_count, fediverse_handle (string|null, "@username@site_host"), own (bool) } }`, 없으면 `404 {error:"not_found"}`. 인증 불필요. 소개(bio)는 내지 않는다(지금 화면에 없다).
  - `GET /api/v1/users/:username/{posts|comments|blog|boosts}?page=N` → `200 { items: [ { kind: "post", post: Post } | { kind: "article", article: Article } ], page, pages, count }`. 네 탭 모두 같은 모양이고 글 탭 세 개는 `kind: "post"`만 나온다. Post는 `PostSerializer`, Article은 `ArticleSerializer`이고 둘 다 `liked_ids`·`boosted_ids`를 보는 사람 기준으로 넘긴다(`viewer: current_user`도 PostSerializer에 넘긴다).
  - 라우트: `get "users/:username", to: "users#show"`, `get "users/:username/:tab", to: "users#activity", constraints: { tab: /posts|comments|blog|boosts/ }`. 둘 다 `format: false, constraints: { username: /[^\/]+/ }`. 기존 `users/:username/blog/:slug`(user_blog_posts#show)보다 뒤에 둔다.
  - `ProfileActivity.page(user:, tab:, viewer:, pagy:) -> ProfileActivity::Page` (`tab`은 `:posts | :comments | :blog | :boosts`, `pagy`는 relation을 받아 `[Pagy, records]`를 돌려주는 람다 — 컨트롤러가 `->(rel) { pagy(:offset, rel) }`로 넘긴다)
  - `ProfileActivity::Page = Data.define(:items, :pagy, :liked_ids, :boosted_ids)` — `items: Array[Post | Article]`, `liked_ids`/`boosted_ids: { "Post" => Array[Integer], "Article" => Array[Integer] }`
  - `Profiles::PolymorphicActivity.resolve`는 이 묶음에서 `ProfileActivity`로 흡수한다(본인 전용 탭 `likes`도 같이 옮겨 `ProfilesController#likes`가 `ProfileActivity`의 같은 해석 함수를 쓰게 한다). 공개 함수 이름: `ProfileActivity.resolve(type_id_pairs) -> Array[Article | Post]` — 폐기 기사와 `Post.visible`이 아닌 글을 거른다.

- [ ] **Step 1: 실패하는 함수 테스트**(`test/functions/profile_activity_test.rb`)
  - `test "posts tab uses standalone visible posts newest first"` — 같은 사용자의 기사 연결 글·초안·폐기 글이 빠지고 created_at desc.
  - `test "comments tab includes kept comments only"`, `test "blog tab orders published blogs by published_at desc"`.
  - `test "boosts tab drops discarded articles and invisible posts"` — 부스트 4건(정상 기사, 폐기 기사, 정상 글, 초안 글) → items 2건, `pagy.count == 4`.
  - `test "liked and boosted ids follow the viewer"` — 다른 사용자가 부스트한 글은 viewer=nil이면 `boosted_ids["Post"]`가 빈 배열.
  - `test "user without actor has empty boosts"`.
- [ ] **Step 2: 실행해 실패 확인** — `PGUSER=postgres mise exec -- bin/rails test test/functions/profile_activity_test.rb` → `NameError: uninitialized constant ProfileActivity`.
- [ ] **Step 3: `ProfileActivity` 구현**하고 `ProfilesController#likes`가 `ProfileActivity.resolve`를 쓰게 바꾼 뒤 `app/functions/profiles/polymorphic_activity.rb`와 그 테스트를 지운다(테스트 케이스 중 유효한 것은 `profile_activity_test.rb`로 옮긴다).
- [ ] **Step 4: 함수 테스트 통과 확인.**
- [ ] **Step 5: 실패하는 요청 스펙**(`spec/requests/api/v1/users_spec.rb`, rswag)
  - 프로필: 200 모양, `own`은 본인 로그인일 때만 true, actor 없는 사용자 `fediverse_handle: nil`·카운트 0, 없는 사용자 404.
  - 탭 4개 각 200과 `kind`, `?page=2`의 `page`/`pages`/`count`, `?page=abc`·`?page=0`은 1페이지로 200, `?page=99999`는 빈 `items`로 200, 없는 사용자 404, 허용되지 않은 탭(`/likes`)은 라우팅 404.
  - 비로그인 `liked`/`boosted` false, 로그인 사용자가 부스트한 항목만 `boosted: true`.
- [ ] **Step 6: 실행해 실패 확인**(라우팅 오류).
- [ ] **Step 7: `Api::V1::UsersController#show`/`#activity`와 `ProfileSerializer` 구현.** `skip_before_action :authenticate_user!`. page 정규화는 Pagy에 맡기되 Step 5의 기대가 깨지면 `SpaMeta#spa_search_page`와 같은 규칙으로 정규화한다.
- [ ] **Step 8: 요청 스펙 통과 확인 후 swagger 재생성.**
- [ ] **Step 9: 계약 fixture** — `spa_contract_fixtures_spec.rb`에 `profile.json`(actor 있는 사용자), `profile_posts.json`(글 2건, 2페이지 이상이 되도록 `pages` > 1), `profile_boosts.json`(기사 1 + 글 1)을 추가하고 `SPA_CONTRACT_WRITE=1`로 생성한다.
- [ ] **Step 10: 검증** — 관련 테스트, `srb tc`, `rubocop <변경 파일>`, `bin/packwerk check`.
- [ ] **Step 11: 커밋** — `feat(api): 프로필 카드와 공개 탭 목록 API`.

### Task 2: 셸 전환·meta·`fediverse:creator`

**Files:**
- Create: `app/controllers/concerns/spa_profile_meta.rb`
- Modify: `config/routes.rb`(프로필 공개 라우트 5개), `app/controllers/concerns/spa_meta.rb`(`Page`에 `fediverse_creator` 추가, `spa_meta_for`에 `"profile"` 분기, 인코딩 검사에 `:username` 포함), `app/views/spa/head.rb`, `app/controllers/api/v1/meta_controller.rb`, `app/components/profiles/activity_tabs.rb`, `spec/requests/api/v1/meta_spec.rb`, `spec/requests/spa_contract_fixtures_spec.rb`, `test/controllers/spa_controller_test.rb`, `swagger/v1/swagger.yaml`
- Create(생성물): `web/contract/meta_profile.json`

**Interfaces:**
- Consumes: Task 1의 사용자 조회 규칙(`User.find_by!(username:)`).
- Produces:
  - 라우트: `get "/@:username", to: "spa#show", defaults: { spa_page: "profile" }, as: :user_profile_base` 그리고 `posts|comments|blog|boosts` 각각 `get "/@:username/<tab>", to: "spa#show", defaults: { spa_page: "profile", tab: "<tab>" }, as: :user_profile_<tab>`. `format: false, constraints: { username: /[^\/]+/ }`는 지금과 같다. `followers|following|likes`는 `profiles#…` 그대로. 정의 위치는 `config/routes.rb` SPA 블록.
  - `SpaMeta::Page`에 `:fediverse_creator`(String?) 멤버 추가 — 기존 생성 지점은 모두 `fediverse_creator: nil`.
  - `SpaProfileMeta#spa_profile_meta(user, tab:) -> SpaMeta::Page`(`tab`은 탭 경로면 문자열, `/@u`면 nil — 라우트 `tab` 기본값이 없는 것으로 구분한다) — 제목은 `/@u`이면 `"@#{username} — #{name}"`, 탭 경로이면 `"@#{username} — #{t("profiles.activity_tabs.#{tab}")}"`(지금 `Show`·`ActivityList` 제목과 같다). actor가 있으면 `fediverse_creator: "@#{username}@#{site_host}"`(`site_host`는 `URI.parse(Fedipub.configuration.site_host).host`). 없는 사용자는 `ActiveRecord::RecordNotFound`.
  - meta API 응답에 `fediverse_creator`(string|null) 키 추가. 셸 `<head>`는 값이 있으면 `<meta name="fediverse:creator" content="…">`.
  - `Components::Profiles::ActivityTabs`의 공개 탭 4개 링크는 `data: { turbo_frame: "_top" }`로 바꿔 frame 밖 전체 방문이 되게 한다(본인 전용 탭 링크는 지금처럼 `activity-list` frame).

- [ ] **Step 1: 실패하는 셸 테스트**(`test/controllers/spa_controller_test.rb`)
  - `/@u`와 탭 4개가 셸을 응답(`<!--HEAD-->` 치환, 제목 일치), 없는 사용자 404, 점 든 username(`ruby.kr`) 200.
  - actor가 있으면 `meta[name="fediverse:creator"][content="@u@<host>"]`, 없으면 그 meta가 없다.
  - 셸 응답에 `Cache-Control: public`이 없다.
  - 남이 `/@u/followers`에 접근 → `/@u`로 리다이렉트 → 따라간 셸의 `meta[name="spa-flash"]`에 `본인만 볼 수 있습니다`.
- [ ] **Step 2: 실패하는 meta API 스펙** — `/@u`, `/@u/blog`의 title·`fediverse_creator`, 없는 사용자 404, 기존 경로 응답에 `fediverse_creator: null`.
- [ ] **Step 3: 실패하는 컴포넌트 테스트** — `ActivityTabs`를 본인으로 렌더하면 공개 탭 링크 4개는 `data-turbo-frame="_top"`, 본인 전용 3개는 `data-turbo-frame="activity-list"`. (테스트 위치는 기존 Phlex 컴포넌트 테스트 관례를 따른다.)
- [ ] **Step 4: 실행해 실패 확인.**
- [ ] **Step 5: 라우트·`SpaProfileMeta`·`Page`·Head·meta API·`ActivityTabs` 구현.** `ProfilesController`의 `show/posts/comments/blog/boosts` 액션은 아직 지우지 않는다(라우트가 더는 가리키지 않을 뿐, Task 4가 지운다).
- [ ] **Step 6: 통과 확인, swagger 재생성, `meta_profile.json` fixture 생성.**
- [ ] **Step 7: 검증** — `bundle exec rspec`, `bin/rails test`, `srb tc`, `rubocop <변경 파일>`, `bin/packwerk check`.
- [ ] **Step 8: 커밋** — `feat(spa): 프로필 셸 전환과 fediverse:creator meta`.

### Task 3: SPA 프로필 화면

**Files:**
- Create: `web/src/pages/profile_show.rs`, `web/src/components/profile_card.rs`
- Modify: `web/src/app.rs`(라우트, `is_spa_path`), `web/src/pages/mod.rs`, `web/src/components/mod.rs`, `web/src/components/pagination.rs`, `web/src/pages/article_search.rs`(Pagination 호출부), `web/src/api.rs`, `web/src/types.rs`, `web/src/meta.rs`, `web/locales/ko.json`, `web/locales/ja.json`, `web/tests/contract.rs`, `web/tests/web.rs`

**Interfaces:**
- Consumes: Task 1 응답 모양, Task 2 meta `fediverse_creator`, 묶음 1의 `PostCard(post, on_reply: None)`, `ArticleCard(article)`, `NotFound`.
- Produces:
  - 타입: `Profile { username, name, avatar_url: Option<String>, followers_count: u64, following_count: u64, fediverse_handle: Option<String>, own: bool }`, `ProfileResponse { user: Profile }`, `#[serde(tag = "kind", rename_all = "lowercase")] enum ActivityItem { Article { article: Article }, Post { post: Post } }`, `ActivityPage { items: Vec<ActivityItem>, page: u32, pages: u32, count: u64 }`. `Meta`에 `#[serde(default)] fediverse_creator: Option<String>`.
  - `api::profile_path(username: &str) -> String`(`/users/<인코딩>`), `api::profile_tab_path(username: &str, tab: ProfileTab, page: u32) -> String`(`/users/<인코딩>/<tab>?page=N`).
  - `enum ProfileTab { Posts, Comments, Blog, Boosts }` + `ProfileTab::from_segment(&str) -> Option<Self>`, `as_segment()`, `label_key()`(`profiles.activity_tabs.*`), `empty_key()`(`profiles.post_list.empty`, `profiles.comment_list.empty`, `profiles.blog_list.empty`, `profiles.boost_list.empty`).
  - `Pagination`을 일반화: `Pagination(href_base: String, page: u32, pages: u32)`, 링크는 `format!("{href_base}page={n}")`. 검색은 `search_href_base(search) -> "/articles?search=<인코딩>&"`, 프로필은 `"/@<username>/<tab>?"`.
  - SPA 라우트: `path!("/:handle")`와 `path!("/:handle/:tab")`를 `<Routes>`의 **맨 끝**(기존 `/:handle/blog/:slug` 뒤)에 둔다. handle이 `@`로 시작하지 않거나 `@`뿐이거나 tab이 네 개 밖이면 요청 없이 `NotFound`.
  - `is_spa_path`: `["", handle]`(`@`로 시작, 길이 > 1, `.`이 들어 있어도 허용 — username에 점이 올 수 있다)과 `["", handle, "posts"|"comments"|"blog"|"boosts"]` 추가. `followers|following|likes`는 false로 남는다.
  - `meta::apply`가 `fediverse_creator`가 있으면 `meta[name="fediverse:creator"]`를 넣고, `PAGE_TAGS`에 그 선택자를 더해 경로 이동 때 지워지게 한다.

- [ ] **Step 1: 실패하는 단위·계약 테스트**
  - `app.rs` `is_spa_path`: true — `/@ruby`, `/@ruby.kr`, `/@ruby/posts`, `/@ruby/boosts`; false — `/@`, `/ruby`, `/@ruby/likes`, `/@ruby/followers`, `/@ruby/following`, `/@ruby/unknown`.
  - `ProfileTab::from_segment` 왕복과 미지원 값 None. `parse_page`(쿼리 `page`가 u32 1 이상 10진 정수가 아니면 1 — 검색 화면과 같은 함수가 있으면 그것을 쓴다).
  - `pagination.rs`: 기존 `page_href` 테스트를 `search_href_base("루비 3")` + `page=2` 기대값 `"/articles?search=%EB%A3%A8%EB%B9%84%203&page=2"`로 옮기고, 프로필 base `"/@ruby/posts?"` + 3 → `"/@ruby/posts?page=3"`.
  - `web/tests/contract.rs`: `profile.json`→`ProfileResponse`, `profile_posts.json`·`profile_boosts.json`→`ActivityPage`(boosts는 두 kind 모두 나오는지), `meta_profile.json`→`Meta`(`fediverse_creator` Some).
- [ ] **Step 2: 실행해 실패 확인** — `cargo test --manifest-path web/Cargo.toml`.
- [ ] **Step 3: 타입·api 경로·`ProfileTab`·`Pagination` 일반화·`is_spa_path`·meta 구현.**
- [ ] **Step 4: 단위·계약 테스트 통과 확인.**
- [ ] **Step 5: 실패하는 wasm 테스트**(`web/tests/web.rs`, 기존 fetch 목 헬퍼 사용)
  - `profile_renders_card_then_tabs_then_list` — 카드(h1 이름, `@username`, 팔로워·팔로잉 수 링크가 `/@u/followers`·`/@u/following`이고 `rel=external`), fediverse 배지 텍스트, 탭 4개, 글 목록, 페이지 이동 링크 `/@u/posts?page=2` 순서.
  - `profile_own_links_only_for_owner` — `own: false`면 설정·팔로우 검색 링크와 본인 전용 탭 3개가 없다. `own: true`면 설정(`/account/edit`)·팔로우 검색(`/actors/lookup`)과 탭 `팔로워`·`팔로잉`·`좋아요`(전체 이동 링크)가 있다. 탭 순서는 Rails `ActivityTabs`와 같다.
  - `profile_tab_switch_keeps_card` — 탭을 바꾸면 목록 요청만 새로 가고 `/users/u` 카드 요청은 1회.
  - `profile_boosts_mixes_articles_and_posts` — 기사 카드와 글 카드가 응답 순서대로, 부스트 표시는 응답의 `boosted` 값대로.
  - `profile_empty_tab_shows_locale_copy` — 빈 `items`에서 탭별 빈 문구.
  - `profile_unknown_user_shows_not_found` — 카드 API 404 → NotFound 화면.
  - `profile_non_at_handle_is_not_found_without_request` — `/ruby` 경로는 요청 없이 NotFound.
  - `fediverse_creator_meta_follows_route` — meta 응답에 값이 있으면 head에 meta가 생기고, 다른 경로로 이동하면 사라진다.
- [ ] **Step 6: 실행해 실패 확인** — `cd web && wasm-pack test --chrome`(대화형, 데스크톱 Chrome에서 결과 확인).
- [ ] **Step 7: `ProfileCard`·`ProfileShow` 구현.** 구성과 순서는 `Views::Profiles::Show#profile_card`/`activity_section`과 `ActivityTabs`를 따른다. 카드 리소스는 handle Memo에만, 목록 리소스는 (handle, tab, page)에 묶는다. 아바타 마크업은 `post_card.rs`의 아바타·이니셜 폴백 방식을 따른다. 탭은 `aria-current="page"`로 현재 탭을 알린다.
- [ ] **Step 8: wasm 테스트 통과 확인**(두 번 실행해 흔들리지 않는지).
- [ ] **Step 9: 검증** — `cargo fmt --check`, clippy(native, `--target wasm32-unknown-unknown`, `--all-targets -- -D warnings`), `cargo test`.
- [ ] **Step 10: 커밋** — `feat(spa): 프로필 화면과 공개 탭`.

### Task 4: 대체된 Rails 공개 탭 코드 삭제와 문서

**Files:**
- Modify: `app/controllers/profiles_controller.rb`(`show/posts/comments/blog/boosts`와 그 전용 private 메서드 삭제, `skip_before_action` 정리 — 남는 액션은 모두 로그인 필요), `app/views/profiles/show.rb`(`activity_content`에서 posts/comments/blog/boosts 분기 삭제, `active_tab` 기본값을 남는 탭 중 하나로), `config/locales/{ko,ja,en}.yml`(참조 0건 키만), `AGENTS.md`(SPA 절 경로 목록·롤백 안내), `config/routes.rb` 주석
- Delete: `app/views/profiles/activity_list.rb`, `app/views/profiles/boost_list.rb`, 그 테스트, 공개 탭을 Rails 화면으로 검사하던 컨트롤러·시스템 테스트(본인 전용 탭 테스트는 남긴다)

**Interfaces:**
- Consumes: Task 2 라우트(공개 탭은 이미 spa#show).
- Produces: 없음(삭제 묶음).

- [ ] **Step 1: 참조 조사** — 지울 상수·메서드·로케일 키마다 `grep -rn` (`app config lib test spec`)을 돌려 보고서에 남긴다: `Views::Profiles::ActivityList`, `Views::Profiles::BoostList`, `ProfilesController#posts|comments|blog|boosts|show`, `liked_ids_for_posts`, `boosted_ids_for_posts`, `post_list_args`, `profiles.post_list`, `profiles.comment_list`, `profiles.blog_list.empty`, `profiles.boost_list`. `profiles.blog_list.*` 중 블로그 작성 화면이 쓰는 키(`drafts_empty`, `published_empty`, `trash_empty` 등)는 남긴다.
- [ ] **Step 2: 남은 Rails 동작을 지키는 테스트 확인** — 본인 전용 탭(`likes/followers/following`) 컨트롤러 테스트가 남아 있고, 남이면 `/@u`로 리다이렉트하는 테스트가 통과하는지 먼저 돌린다.
- [ ] **Step 3: 삭제·수정.** `ProfilesController`에 남는 액션: `followers`, `following`, `likes`(+ `set_user`, `require_own_profile`, `render_activity_page`, `render_show_with_activity`, `activity_list_component`의 남는 분기). `ProfilesController#likes`의 비로그인 접근은 지금처럼 로그인으로 보낸다.
- [ ] **Step 4: 문서** — AGENTS.md SPA 절의 대체 경로 목록에 `/@:username`, `/@:username/{posts,comments,blog,boosts}`를 더하고 롤백은 이 PR revert라고 적는다(SPA 블록만 지우면 `user_profile_*_path` NameError). `config/routes.rb` SPA 블록 주석도 맞춘다.
- [ ] **Step 5: 전체 검증** — `bundle exec rspec`, `bin/rails test`, `bin/rake quality`(4개 수치 기록), `srb tc`, `rubocop <변경 파일>`, `bin/packwerk check`, swagger 재생성 diff 없음 확인.
- [ ] **Step 6: 커밋** — `chore(profiles): SPA로 대체된 프로필 공개 탭 Rails 코드를 지운다`.

---

## Decisions (이 계획에서 정한 것)

- **네 탭 모두 섞인 항목 모양(`{kind, …}`)으로 낸다.** — SPA 목록 렌더 경로가 하나가 되고, 묶음 3의 좋아요 탭이 그대로 쓴다. 스펙의 "글 탭은 Post"보다 모양이 한 겹 깊어진다.
- **프로필 API에 소개(bio)를 내지 않는다.** — 스펙 카드 항목에 있지만 지금 `Views::Profiles::Show`가 그리지 않는다. 화면 변경이 비목표라 지금 화면을 따른다.
- **`Profiles::PolymorphicActivity`를 `ProfileActivity`로 흡수하고 본인 전용 `likes`도 같은 필터를 쓴다.** — 묶음 3 전까지 Rails 좋아요 탭도 폐기·초안 글을 거르게 된다(작은 동작 변화, 같은 반목표를 막는다).
- **Rails `ActivityTabs`의 공개 탭 링크를 `_top`으로.** — 본인 전용 탭(Rails)에서 SPA 탭으로 갈 때 frame 안에 셸이 들어가지 않게 한다.
