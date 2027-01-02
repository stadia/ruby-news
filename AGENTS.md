# AGENTS.md

AI 에이전트를 위한 프로젝트 룰북입니다.

## 절대 규칙

- 모든 응답은 한국어로 작성하고, 로그와 명령어 출력은 원문 그대로 유지한다.
- 코드 변경 전후의 맥락과 테스트 결과를 커밋 메시지 또는 PR 설명에 기록한다.
- 테스트와 검증은 PostgreSQL 기준으로 수행하며, 필요하면 `TEST_DATABASE_URL`을 우선 사용한다.
- PostgreSQL 확장이 필요한 이 프로젝트를 SQLite 기준으로 해석하거나 검증하지 않는다.
- 인증은 Devise 젬 기반. `current_user` 헬퍼 사용 (not `Current.user`). 모듈: database_authenticatable, registerable, recoverable, validatable, rememberable. OmniAuth 콜백은 커스텀 컨트롤러(`app/controllers/users/`)가 맡고, OAuth 가입 마무리를 포함한 계정 화면은 모두 SPA가 맡는다.
- `Article`의 AI 요약, embedding, soft-delete(`deleted_at`; 상태 확인은 `discarded?`), `social_post_ids` JSONB 구조를 무시하고 수정하지 않는다.
- 댓글 기능 수정 시 `awesome_nested_set` 구조와 `CommentThread::MAX_DEPTH` 제한을 깨뜨리지 않는다.
- Tailwind v4에서 이름이 바뀐 유틸리티는 v4 명칭을 사용한다 (예: `break-words` → `wrap-break-word`).
- Tailwind CSS 색상 클래스는 직접 쓰지 않고, 항상 시맨틱 토큰을 사용한다.
- 기본 locale은 한국어로 유지하고, 새 번역 키는 `config/locales/ko.yml`에 추가한다.
- 날짜와 시간 표시는 `l(Time.current, format: :short)` 규칙을 따른다.
- PostgreSQL 확장, 한국어 요약, 로컬라이제이션 등 운영 환경 전제를 무시한 채 production과 다른 방향으로 구현하지 않는다.
- 뷰와 컴포넌트는 Phlex 기반으로 작성하며, ERB 템플릿을 새로 만들지 않는다.
- UI 요소는 RubyUI 컴포넌트(`RubyUI::Card`, `RubyUI::Avatar`, `RubyUI::DropdownMenu`, `RubyUI::Popover`, `RubyUI::Switch`, `RubyUI::Checkbox` 등)를 우선 사용하고, 해당하는 컴포넌트가 없을 때만 직접 마크업한다.
- UI를 구현할 때 필요한 컴포넌트가 있으면 먼저 `app/components/ruby_ui` 아래 기존 RubyUI 컴포넌트를 찾고, 없을 때만 새로 만든다.
- RubyUI 컴포넌트 수정은 프로젝트 전반에 영향을 주는 공통 규칙 변경이 꼭 필요한 경우에만 한다. 화면 단위 요구사항은 호출부의 class 조정이나 별도 앱 컴포넌트로 해결하는 것을 우선한다.
- 보조 액션 묶음은 `RubyUI::DropdownMenu` 또는 `RubyUI::Popover`를 우선 검토하고, 설정형 on/off 값은 `RubyUI::Switch`, 다중 선택과 동의/필터 항목은 `RubyUI::Checkbox`를 우선 사용한다.
- 아이콘은 PhlexIcons의 Hero 아이콘(`Hero::IconName`)을 우선 사용한다. 브랜드 로고(Google, Apple, GitHub 등)처럼 Hero 아이콘에 해당하지 않는 경우에는 공식 가이드라인을 따르는 SVG를 직접 사용할 수 있다.
- 디자인 및 UI 작업은 `DESIGN.md`의 지침(시맨틱 토큰, 컴포넌트 규칙, 색상 전략, 접근성 기준 등)을 따른다.

## 권장 규칙

- 변경 작업 전 `Article`, `Site`, `User`, `Comment`의 역할과 제약을 먼저 확인하고 영향 범위를 검토한다.
- Ruby 코드에 타입 힌트를 추가하거나 수정할 때는 inline RBS 스타일을 사용한다.
- RED, GREEN 테스트주도개발 방법에 따라 구현 코드보다 먼저 테스트 코드를 작성한 후 구현 코드를 작성한다.
- 서비스 객체를 만들거나 수정할 때는 기존 `OperationService` 을 상속하여 ROP 패턴을 따른다. 단순한 유틸리티성 서비스는 `class << self` 를 사용한 함수 모듈로 작성한다.
- 소셜 미디어 연동 코드는 `SocialMediaService` 기반 구조와 플랫폼별 서비스 분리를 유지한다.
- 변경을 마무리하기 전에 테스트 여부와 미실행 사유를 명확히 남긴다.
- **젬을 올리면(`bundle update`, `bundle add`, Gemfile 수정) 같은 커밋에서 `bin/tapioca gem`을 돌린다.** `srb tc`는 `sorbet/rbi/gems`의 파일을 그대로 읽을 뿐 Gemfile.lock과 맞는지 묻지 않아, RBI 드리프트는 로컬에서 전혀 보이지 않다가 CI의 `tapioca gem --verify`에서 터진다. `Gemfile.lock`이 스테이징되면 lefthook의 `tapioca-gem-drift` 훅이 이를 검사한다(검증만 하고 재생성은 하지 않는다). 로컬 생성은 herb·reactionview RBS 리라이터 우회 패치가 필요하다: `RUBYOPT="-r$PWD/sorbet/tapioca/skip_broken_rbs_rewrite.rb" bin/tapioca gem`. Dependabot bundler PR은 `.github/workflows/dependabot-rbi.yml`이 같은 방식으로 RBI를 재생성해 커밋하고 CI를 다시 돌린다.
- **`db/schema.rb`는 커밋 대상이다. 마이그레이션을 추가하면 덤프된 schema.rb를 같은 커밋에 넣는다.** CI는 두 가지를 검사한다. `Check db/schema.rb round-trips`는 커밋된 schema.rb를 로드한 뒤 다시 덤프해도 같은지를 본다. `Check db/schema.rb matches migrations`는 schema.rb 없이 새 DB에 전체 마이그레이션을 돌린 덤프가 커밋된 파일(`git show HEAD:db/schema.rb`)과 같은지를 본다.
  - **커밋할 schema.rb는 schema.rb를 치운 새 DB에서 전체 마이그레이션을 돌려 얻은 덤프여야 한다.** 평소 쓰는 개발 DB의 덤프에는 로컬 드리프트(#934)가 섞여 CI diff가 실패한다. PostgreSQL 메이저 버전(18)과 확장 구성(ra-pg 이미지)도 CI와 맞춘다. 제약식 역파싱과 `enable_extension` 목록이 환경에 따라 달라진다.
    ```sh
    mv db/schema.rb /tmp/schema.rb.bak
    TEST_DATABASE_URL=postgres://localhost:5432/ra-news_schema_check RAILS_ENV=test bin/rails db:drop:primary db:create:primary db:migrate:primary
    ```
    development의 `db:drop`은 test DB와 cache/queue SQLite까지 함께 지우므로, 위처럼 별도 DB에 `:primary` 태스크를 쓴다.
  - schema.rb가 있으면 빈 DB의 `db:migrate`는 schema.rb를 먼저 로드하고, 그 버전 이후의 마이그레이션만 실행한다(`DatabaseTasks#initialize_database`). 그래서 schema.rb를 둔 채로는 마이그레이션 전체를 검증할 수 없다.
  - 컬럼을 추가하는 마이그레이션에 `db:migrate:redo`를 쓰지 않는다. down의 `remove_column`(`DROP COLUMN`)은 그 컬럼이 들어간 인덱스와 제약을 CASCADE 없이도 자동으로 지운다. *나중* 마이그레이션이 만든 인덱스도 함께 사라지고, 재-up은 컬럼만 복구한다.
  - varchar 컬럼에 `IN (...)` CHECK 제약을 걸지 않는다. 마이그레이션으로 만든 DB와 schema.rb로 만든 DB에서 역파싱 결과가 달라 schema.rb가 흔들린다. `column::text = ANY (ARRAY[...]::text[])`로 쓴다(`20260925000000_normalize_oauth_accounts_provider_check`).
  - 앱 테이블은 `ra_news` 스키마에 있다(`20260330052833_create_ra_news_schema`). schema.rb의 `create_schema ... if_not_exists: true`는 `config/initializers/schema_dumper_create_schema.rb`가 붙인다.
  - `.dockerignore`는 의도적으로 `/db/schema.rb`를 이미지에서 뺀다. 그래서 프로덕션의 새 DB `db:prepare`는 항상 마이그레이션 경로를 탄다.
- **계층 경계는 Packwerk로 검사한다(`docs/architecture-layers.md`).** `package.yml`에 `layer`를 둔 패키지는 같은 층이나 아래 층(presentation → application → domain → infrastructure)만 참조한다. `bin/packwerk check`가 새 위반에서 실패하면 `update-todo`로 덮지 말고 의존 방향을 고친다. 패키지 설정을 바꾸면 `bin/packwerk-layer-probe`로 검사가 살아 있는지 확인한다.
- 관련 배경 문서가 필요하면 `docs/CLAUDE_WORKFLOW.md`, `docs/postgresql-extensions.md`를 우선 참고한다.
- 뷰 클래스는 `Views::Base`를, 컴포넌트 클래스는 `Components::Base`를 상속한다.
- `OperationService`(`Dry::Operation`)의 `call` 메서드에서 `return Failure(:x)`를 직접 반환하면 `Dry::Operation`이 이를 `Success(Failure(:x))`로 감싸버린다. `Failure`를 반환하려면 반드시 `step`을 통해야 한다. guard clause도 `step validate_something(...)` 형태로 호출한다.
- **`class` 대신 `module` 우선 원칙** (ref: Dave Thomas, "Eliminating the `class` Keyword from Ruby"):
  - **오브젝트 팩토리가 아니면 module이다.** 인스턴스 변수, 인스턴스 메서드, 생성자가 없다면 `class`가 아니라 `module`(+ `class << self`)로 작성한다. 함수 모듈의 self 스타일은 `class << self` 로 통일한다(`module_function`·`extend self`는 쓰지 않는다).
  - **추상 기반 클래스(abstract base class)는 Ruby에 필요 없다.** 상속으로 메서드를 주입하는 대신 mixin(`include`/`extend`/`prepend`)을 사용한다. (Rails 프레임워크의 `ApplicationRecord`, `ApplicationController` 등은 예외)
  - **`new` 직후 invalid한 상태면 안 된다.** 생성자에서 모든 필수 값을 받아 유효한 객체만 만들어야 한다. `new` 후 setter 호출이 필요하다면 클래스 설계가 잘못된 것이다.
  - **함수 모듈(`class << self`)의 위치는 `app/functions/`다.** `app/services/`는 상태를 가진 서비스 객체, `OperationService` 상속 객체, 또는 인스턴스 기반 협력 객체에만 사용한다. 단순 함수성 모듈을 습관적으로 `services`·`models` 아래 두지 않는다.
  - **함수 모듈 이름에 불필요한 `_service` postfix를 붙이지 않는다.** 함수 모듈은 `RegistrationService`, `CallbackService`보다 `Registration`, `Callbacks`, `UserMatcher`처럼 역할이 바로 드러나는 이름을 사용한다.
  - **함수 모듈의 진입점 이름을 무조건 `call`로 짓지 않는다.** `call`은 서비스 객체 관용구에 가깝다. `app/functions/` 아래의 함수 모듈은 `match_user`, `suggest_username`, `build_auth_result`, `register_user`처럼 도메인 의미가 드러나는 메서드명을 우선 사용한다.
- **여러 값을 묶어 반환·전달할 때는 untyped Hash 대신 불변 값 객체(`Data.define`)를 쓴다.**
  - `{ success: ..., user: ... }`처럼 결과를 Hash로 반환하지 않는다. `Result = Data.define(:success, :user)`로 정의해 오타 시 `nil` 대신 `NoMethodError`가 나도록 하고, 불변성·값 동등성을 확보한다.
  - bool 필드는 `success?`처럼 술어 메서드를 블록으로 함께 정의해 호출부에서 `result.success?`로 읽히게 한다.
  - 가변 상태가 필요 없는 데이터 묶음에는 `Struct`보다 `Data`(불변)를 우선한다. Success/Failure 모나드는 도입하지 않는다(실패는 가드절·예외로 처리).
  - **`Data.define`에는 심볼만 넘기고, 멤버 타입은 `sorbet/rbi/shims/data_definitions.rbi`에 쓴다.** 인자 줄에 `#:` 주석을 달지 않는다.
    - 이유: rbs-inline과 Sorbet이 같은 `#:` 문법을 다르게 읽는다. rbs-inline은 `Data.define(:path, #: String)`을 멤버 타입 선언으로 읽지만, Sorbet은 `--enable-experimental-rbs-comments` 아래에서 줄 끝 `#:`를 "그 줄 표현식에 대한 타입 단언"으로 읽어 `:path` **심볼**이 `String`이라는 단언으로 해석한다. 단언 실패 → 인자 타입 불일치 → 상수가 클래스로 해석되지 않음(`Constant Entry is not a class or type alias`)까지 연쇄된다.
    - 이 오류는 sorbet-runtime과 무관하다. `T.must`/`T.let` 없이 표기만 바꿔서 제거된다.
    - **`Data.define(...) do ... end` 블록 안에 타입 주석을 넣는 우회는 쓰지 않는다.** rbs-inline은 블록 내부를 파싱하지 않아(`Style/RbsInline/DataDefineWithBlock` cop 메시지) `@rbs`든 `@rbs!`든 생성 RBS는 `untyped`가 되고, Sorbet도 블록 주석을 읽지 않는다. cop만 4종 더 꺼야 하고 얻는 것이 없다.
    - **감수한 대가**: 타입이 살아 있는 RBS를 만드는 표기는 인자 줄 `#:` 하나뿐이므로, 이 규칙 아래에서 rbs-inline 생성물은 멤버가 `untyped`가 된다. 현재 `sig/` 생성과 `rbs collection`은 2026-08-05에 제거됐고(#906) `#:`의 유일한 소비자가 Sorbet이라 실질 손해가 없다. **RBS 생성을 되살린다면 이 규칙을 재검토해야 한다.**
    - 위 표기를 강제하기 위해 `Style/RbsInline/MissingDataClassAnnotation` cop은 `.rubocop.yml`에서 끈다(이 cop이 요구하는 표기가 곧 Sorbet을 깨뜨리는 표기다). 나머지 `Style/RbsInline/*`는 켜 둔다.

## SPA(`web/`) 규칙

- SPA로 대체하는 경로(`/`, `/articles`(검색어 포함), `/articles/new`, `/others`, `/feed`, `/account/blog`, `/about`, `/privacy-policy`, `/terms`, `/tag/:keyword`, `/articles/:slug`, `/posts/:id`, `/@:username`, `/@:username/{posts,comments,blog,boosts}`, `/@:username/{likes,followers,following}`, `/@:username/blog/:slug`, `/blog_posts/new`, `/blog_posts/:id/edit`, `/login`, `/account/signup`, `/passwords/new`, `/passwords/edit`, `/confirmation/new`, `/account/edit`, `/account/password`, `/account/oauth-signup`, `/:provider/result`(slack·discord만))의 화면은 `web/`(Leptos)에서 작성한다. 경로 전환은 `config/routes.rb`의 SPA 블록 하나에 모여 있다(블로그 상세만 프로필 라우트 쪽에 있다). 대체된 Phlex 화면(`Views::Home::Index`, `Views::Articles::Index/New/Others/Tagged/Show`, `Views::Posts::Show`, `Views::Profiles::Show/ActivityList/BoostList/FollowList/LikeList`, `ProfilesController`, `Views::Activities::Feed`, `Views::BlogPosts::Index`, `Views::BlogPosts::Edit`, `Components::Posts::BlogEditor`, `BlogPostsController`, `FeedController`, `PostsController`, `LikesController`, `BoostsController`, `Components::Posts::PostCard/PostForm/PostThread/ReplyForm`, `Components::Likes::Button`, `Components::Boosts::Button`, `Components::Articles::Article`, `Views::Posts::CreateTurboStream`, `Views::Likes/Boosts::ToggleTurboStream`, `Views::Home::About/PrivacyPolicy/Terms`, `Components::Home::DocSection`, `Views::Sessions::New`, `Users::SessionsController`, `Components::OauthButton::Google/Apple/Github`, `Views::Users::New`, `Views::Passwords::New/Edit`, `Views::Confirmations::New`, `Users::PasswordsController`, `Components::Users::Form::NewFields/PasswordFields`, `Views::Users::Edit`, `Views::Users::Password`, `Components::Users::Form`(+`Header/ErrorMessages/PersistedFields/Actions/InputStyling`), `Components::Users::PwdForm`, `Views::Users::OauthSignup`, `Users::OauthRegistrationsController`, `Views::Oauth::Result`, `Components::Pagination`, `Components::LoginRequired`, `Components::Users::User`)은 지웠으므로 롤백은 블록 삭제가 아니라 해당 PR(홈은 #1245·#1246, 기사 화면은 #1242 등, 검색·등록 화면은 #1248~#1251 스택 역순, 글·블로그 상세는 #1253, 프로필·공개 탭은 #1254, 프로필 본인 전용 탭은 #1255, 피드와 글 쪽 HTML 정리는 #1265, 소개·개인정보처리방침·이용약관은 #1274, 블로그 관리 목록은 #1284, 블로그 편집기는 #1290, 로그인 화면은 #1294, 가입·비밀번호 재설정·확인 메일 화면은 #1295, 계정 편집·비밀번호 변경은 #1296, OAuth 가입 마무리·연동 결과는 #1297)을 revert로 한다(블록만 지우면 `/articles/:slug` 301 루프와 `articles_path`·`new_article_path`·`others_path`·`feed_path`·`about_path`·`privacy_policy_path`·`terms_path`·`tag_path`·`post_path`·`user_profile_*_path`·`account_blog_path`·`new_blog_post_path`·`edit_blog_post_path`·`new_user_session_path`·`new_user_registration_path`·`new_user_password_path`·`edit_user_password_path`·`new_user_confirmation_path`·`edit_user_registration_path`·`account_password_path`·`new_user_oauth_registration_path`·`oauth_result_path` `NameError`가 발생한다). 프로필 본인 전용 탭의 접근 제한은 `SpaController`가 맡고(비로그인은 로그인, 남의 탭은 그 사람의 프로필로 되돌린다), 팔로우 수락·거절·언팔로우는 `/api/v1`이 맡는다. 피드 작성·답글·좋아요·부스트는 `/api/v1`이 맡고(`POST /api/v1/posts`, `/api/v1/{articles,posts}/:id/{like,boost}`), 블로그로 넘기는 본문은 `POST /api/v1/blog_drafts`가 보관한다. 블로그 관리 목록(`/account/blog`)의 삭제·복원·영구 삭제는 `/api/v1/blog_posts`가 맡고(`DELETE /api/v1/blog_posts/:id`, `PATCH .../undiscard`, `DELETE .../permanent`), 로그인 전용 셸이다(`SpaController`). Rails에 남는 글 쪽 HTML은 없다. 블로그 편집기(`/blog_posts/new`, `/blog_posts/:id/edit`)는 로그인 전용 셸이고(`SpaController`가 본인 글만 연다), 저장·발행은 `/api/v1/blog_posts`, 작성창에서 넘어온 보관본 조회는 `GET /api/v1/blog_drafts/:key`가 맡는다. Rails에 남는 기사 화면은 `/articles/:slug.md`뿐이고, 기사 등록은 `POST /api/v1/articles`가 맡는다. SPA 로그인·로그아웃은 `/api/v1/auth`가 맡는다(`POST /api/v1/auth/login`의 `session_only`, `DELETE /api/v1/auth/logout`; Rails 화면 헤더는 Turbo `DELETE /logout` 사용). 로그인 셸(`/login`)의 OAuth 버튼은 head의 `csrf-param`·`csrf-token`·`spa-oauth` meta로 OmniAuth POST 폼을 만들고, 가입(`POST /api/v1/auth/signup`)·비밀번호 재설정 메일 요청과 새 비밀번호 설정(`/api/v1/auth/password`)·확인 메일 재전송(`/api/v1/auth/confirmation`)도 `/api/v1/auth`가 맡고, 메일의 확인 링크 처리(`GET /confirmation`)만 Rails에 남는다(잘못된 토큰은 `/confirmation/new`로 돌려보낸다). 로그인 상태로 `/account/signup`·`/passwords/new`·`/passwords/edit`을 열면 `SpaController`가 `/`로 돌려보내고, `/passwords/edit`에 토큰이 없으면 `/login`으로 보낸다. 계정 수정·비밀번호 변경(`/account/edit`, `/account/password`)은 로그인 전용 셸이고(`SpaController`), 저장은 `/api/v1/account`(`PATCH`, `PUT /password`)가 맡는다. OAuth 가입 마무리(`/account/oauth-signup`)는 세션의 `oauth_signup`이 없으면 `SpaController`가 `/login`으로 돌려보내는 no-store 셸이고, 입력값 조회·가입 완료는 `/api/v1/auth/oauth_signup`이 맡는다. 연동 결과(`/slack/result`, `/discord/result`)는 서버 상태 없이 쿼리(`success`·`channel_name`·`error`)만 읽는 셸이고, slack·discord 외 provider는 404이며 `/:provider/install`이 지원하지 않는 provider를 받으면 홈으로 알림과 함께 돌려보낸다. 아바타가 든 `PATCH`는 multipart라 JSON 면제를 받지 못하므로 `X-CSRF-Token`(셸 `csrf-token` meta)을 싣고, 토큰은 셸과 같은 출처일 때만 보낸다.
- `web/`은 바깥 파일을 참조하지 않는다. 백엔드와는 `swagger/v1/swagger.yaml`, meta 계약, 같은 출처 세션 쿠키로만 연결된다. 셸 head의 `spa-config`·`spa-flash` meta와 `spa-session` meta(로그인한 요청의 셸에만 `user`로 실린다. 헤더가 `/account` 응답 전에 계정 항목 자리를 잡는 힌트다)와 `spa-oauth` meta(로그인 셸 전용)와 `csrf-param`·`csrf-token` meta(로그인 셸과 계정 셸 `/account/edit`·`/account/password`)도 이 계약에 속한다. `config/spa/config.json`의 키를 바꾸면 `web/src/config.rs`의 `Config`와 함께 바꾼다(어긋나면 SPA가 조용히 config.json 요청으로 되돌아간다).
- SPA의 버튼·입력창은 `web/src/components/ui/`의 공용 컴포넌트를 먼저 쓴다. 화면마다 클래스 상수를 새로 만들지 않고, 필요한 모양이 없으면 공용 컴포넌트에 variant를 더한다. 외부 UI 크레이트는 추가하지 않는다.
- SPA 문구는 `web/locales/{ko,ja}.json`에 추가한다(새 번역 키는 `config/locales/ko.yml`에 둔다는 규칙의 예외). 정적 문서(`docs.*`)는 번역하지 않아 `ja.json`에도 같은 한국어를 둔다.
- 디자인 토큰·접근성 규칙(`DESIGN.md`)은 SPA에도 똑같이 적용한다. `web/style/tokens.css`는 런타임에 Rails 파일을 참조하지 않는 사본이며, 공통 토큰을 바꾸면 두 파일을 같은 PR에서 동기화한다.
- API 응답 모양을 바꾸면 같은 PR에서 `SPA_CONTRACT_WRITE=1 bundle exec rspec spec/requests/spa_contract_fixtures_spec.rb`로 `web/contract/`를 다시 만든다.

## Phlex 컴포넌트·스타일링 규칙

- 화면은 기존 컴포넌트를 조합해 만든다. 같은 패턴의 컴포넌트가 있으면 raw HTML/Tailwind로 다시 짜지 않는다.
- 맞는 컴포넌트가 없는 반복 패턴은 페이지에 인라인으로 짜지 않고, 먼저 `Components::Base`를 상속한 컴포넌트로 만든 뒤 사용한다.
- 컴포넌트가 `variant`/`size` 같은 prop을 제공하면 raw class 대신 prop으로 스타일을 지정한다 (예: `RubyUI::Button(variant: :primary, size: :lg)`, not `class: "bg-..."`).
- 컴포넌트 네임스페이스를 생략하지 않는다 (`RubyUI::Button`, not `Button`).
- Phlex 컴포넌트에 인라인 `style=""` 속성을 넣지 않는다.
- 스타일시트를 새로 만들지 않는다. 새 색상·토큰이 필요하면 `app/assets/tailwind/tokens.css`에 시맨틱 토큰으로 추가하고, 일회성 클래스로 해결하지 않는다.
- 다크 모드 등 테마 전환은 컴포넌트별 오버라이드가 아니라 루트 요소의 `theme-dark` 클래스(`dark:` variant)로 처리한다.

## 도구 사용 규칙

- 라이브러리나 런타임 구조를 조사할 때는 가능한 경우 MCP 서버나 CLI 같은 제공 도구를 목적에 맞게 사용한다.
- 제공된 도구가 더 적합한 작업인데 무조건 파일 전체를 읽거나 비효율적인 방식만 고집하지 않는다.
- 최신 라이브러리 문서나 예제가 필요하면 Context7을 사용하고, `resolve-library-id` 후 `query-docs` 순서로 진행한다.
- 복잡한 문제를 단계적으로 풀어야 할 때는 Sequential Thinking을 사용한다.
- Ruby 코드의 정의 탐색, 참조 찾기, 심볼 검색 등에는 ruby-lsp를 적극 활용한다.

## 외부 프로젝트 경로

- **fedipub**: `../federails` — 젬 이름은 fedipub으로 바뀌었지만 저장소 디렉터리 이름은 `federails` 그대로다. fedipub 관련 코드 조회·수정 시 반드시 이 로컬 경로를 사용한다. 번들러 캐시(`~/.local/share/mise/.../bundler/gems/fedipub-*`)는 읽지 않는다.
- fedipub 수정이 필요하거나 원인이 fedipub에 있다고 판단되면, 앱에서 임시 우회 패치를 넣기 전에 반드시 `../federails`를 직접 확인하고 그 저장소에서 우선 수정한다.

## graphify

This project has a knowledge graph at graphify-out/ with god nodes, community structure, and cross-file relationships.

When the user types `/graphify`, use the installed graphify skill or instructions before doing anything else.

Rules:
- For codebase questions, first run `graphify query "<question>"` when graphify-out/graph.json exists. Use `graphify path "<A>" "<B>"` for relationships and `graphify explain "<concept>"` for focused concepts. These return a scoped subgraph, usually much smaller than GRAPH_REPORT.md or raw grep output.
- Dirty graphify-out/ files are expected after hooks or incremental updates; dirty graph files are not a reason to skip graphify. Only skip graphify if the task is about stale or incorrect graph output, or the user explicitly says not to use it.
- If graphify-out/wiki/index.md exists, use it for broad navigation instead of raw source browsing.
- Read graphify-out/GRAPH_REPORT.md only for broad architecture review or when query/path/explain do not surface enough context.
- After modifying code, run `graphify update .` to keep the graph current (AST-only, no API cost).

## Test Profiling (TestProf)

테스트가 느릴 때 원인을 찾는 계측 도구. **전부 ENV 변수로만 켜지며, 변수 없이 실행하면 아무 영향이 없다.** minitest / RSpec 양쪽에 붙어 있고, `bin/rails test`와 `bundle exec rspec` 모두 아래 변수를 그대로 받는다.

### 어디에 시간이 쓰이는가 (EventProf)
```sh
EVENT_PROF=sql.active_record bin/rails test          # 그룹별 SQL 시간 순위
EVENT_PROF=sql.active_record EVENT_PROF_EXAMPLES=1 bundle exec rspec   # 테스트 단위까지
```
`sql.active_record` 외에 `ActiveSupport::Notifications` 이벤트라면 무엇이든 쓸 수 있다(`render_template.action_view`, `process_action.action_controller` 등). `EVENT_PROF_RANK=count`로 시간 대신 호출 수 기준 정렬, `EVENT_PROF_TOP=N`으로 표시 개수 조정.

### 어떤 종류의 테스트가 느린가 (TagProf)
```sh
TAG_PROF=type bundle exec rspec
```

### 어떤 코드가 느린가 (Vernier — 플레임그래프)
```sh
TEST_VERNIER=1 bin/rails test
```
`tmp/test_prof/vernier-report-wall-total.json`이 생성된다. https://profiler.firefox.com 에 올려서 본다.
`TEST_VERNIER=boot`으로 부팅 구간만, `TEST_VERNIER_MODE=retained`로 메모리 프로파일링.

### 그 외
- `TEST_MEM_PROF=alloc bin/rails test` — 메모리 할당 상위 테스트 (모드는 `alloc`/`rss`/`gc` 셋뿐이고, 그 밖의 값은 에러 없이 `rss`로 폴백한다)
- `SAMPLE=100 bin/rails test` — 전체에서 100개만 무작위 샘플 실행

### CI에서 보기
`profile.yml` 워크플로가 **매일 03:00 KST에** main의 두 스위트를 프로파일한다. CI와 별개라 계측이 깨져도 머지를 막지 않는다(테스트 통과 여부는 `test` 잡이 판정한다).

PR과 main push에서는 돌지 않는다. 별도 잡이라 셋업과 두 스위트 실행이 통째로 중복된다. 특정 브랜치를 프로파일하려면 Actions 화면의 Run workflow로 돌리거나 로컬에서 위 명령을 직접 돌린다.

- **표**: Actions 실행 요약 화면에 EventProf·TagProf 결과가 바로 뜬다. `bin/test-profile-summary`가 로그에서 리포트 블록만 뽑아 `$GITHUB_STEP_SUMMARY`에 쓴다.
- **플레임그래프**: `test-profile` 아티팩트(보존 7일)를 내려받아 Vernier JSON을 https://profiler.firefox.com 에 올린다. 두 러너의 산출물은 `TEST_PROF_REPORT` 접미사로 갈라져 있다(`...-minitest.json`, `...-rspec.json`).

로그 파싱이 필요한 이유: TestProf는 Vernier를 뺀 리포트를 파일로 내보내지 않고 리포터가 표준출력에 직접 찍는다.

### 주의
- 이 프로젝트는 fixtures 기반이므로 FactoryProf / FactoryDoctor는 해당 없음.
- minitest 6.0이 젬 플러그인 자동 탐색을 없앴으므로 `test/test_helper.rb`가 `Minitest.load "test_prof"`로 명시 등록한다. 이 줄을 지우면 minitest 쪽 EventProf/TagProf가 조용히 동작하지 않는다.
- 산출물은 `tmp/test_prof/`에 쌓이며 `.gitignore`의 `/tmp/*`가 이미 덮는다.

## Quality Gates

This project uses automated quality gates. **Run `bin/rake quality` before declaring any task complete.** Report the gate numbers in your response so regressions are visible.

### Gates and thresholds
`config/quality_thresholds.yml` is the source of truth for thresholds. The gates measure SimpleCov line/branch coverage and Flog method/class maxima.
Flog measures `app/` and `lib/quality/`, excluding views, components, and independent CLI skill bundles in `app/skills/` (also excluded from Zeitwerk autoloading).
CI runs `bin/rake quality` in the `quality` job after the `test` runners finish; a failed gate fails the job.

### Coverage snapshot note
- `bin/rake quality` reads coverage from `coverage/.quality_last_run.json` first.
- Locally, `bin/rails test` (full suite) refreshes that snapshot; partial test runs only update `coverage/.last_run.json` so they do not lower the quality gate coverage baseline.
- To refresh merged coverage locally, run `bundle exec rspec`, then `bin/rails test`, then `bin/rake quality`.
- In CI, RSpec and Minitest run on separate runners, each running two parallel shards against separate databases via `bin/ci-test-lanes`, and the `quality` job merges their coverage with `bin/persist-merged-coverage` into `coverage/.quality_last_run.json` before `bin/rake quality`.
- Use the current gate output as the baseline; do not rely on historical measurements in this document.

### RubyCritic (참고 리포트, 게이트 아님)
복잡도 × 변경 빈도로 우선 검토 후보를 고를 때 `bin/rubycritic`을 쓴다. 앱 번들과 분리된 `tools/rubycritic/Gemfile`로 돌아 앱의 `Gemfile.lock`·gem RBI에 영향이 없다. 처음에는 `BUNDLE_GEMFILE=tools/rubycritic/Gemfile bundle install`로 설치한다. 범위·churn 산정·기준선은 `docs/quality/rubycritic.md`. 점수만 올리려는 일괄 수정은 하지 않는다.
