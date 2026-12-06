# SPA 5단계 — 피드

## 배경과 목표

1~4단계에서 홈·기사·글 상세·프로필을 SPA(`web/`, Leptos)로 옮기고 대체된 Phlex를 지웠다(#1242~#1257). 최종 목표는 Phlex 화면을 모두 없애는 것이고(사용자: "Phlex 전부 없애는 게 목표. 피드부터 가자"), 이번 단계는 로그인 사용자의 첫 화면인 피드 `/feed`를 옮긴다.

피드는 남은 Phlex 중 글 쪽 공통 조각(`PostCard`·`PostForm`·`PostThread`·`ReplyForm`)과 turbo stream 응답, 좋아요·부스트 HTML 토글을 붙잡고 있는 마지막 화면이다. 피드를 옮기면 이것들을 한꺼번에 지울 수 있다.

1단계 스펙(`2026-12-01-rails-api-spa-split-design.md`)의 경계(같은 출처, OpenAPI, 쿠키 인증, meta 계약)와 AGENTS.md의 SPA 규칙을 그대로 따른다.

## 목표 / 비목표 / 반목표

**목표**
- `/feed`를 SPA 셸이 응답하고 SPA가 그린다. 로그인 전용이다.
- 피드 작성창(새 글, 피드 안 답글, 블로그로 넘기기)을 SPA로 옮긴다.
- 대체된 Phlex 뷰·컴포넌트·Stimulus 컨트롤러·turbo stream과 Rails 액션·라우트를 지운다.

**비목표**
- 블로그 작성·편집 화면(`/blog_posts/*`, `/account/blog`), 원격 계정(`/actors/*`, `/followings/new`), 인증·계정 화면, 정적 페이지(about·privacy·terms). 정적 페이지는 피드와 섞지 않고 별도 작은 PR로 낸다(설계 판단: 리뷰 단위를 작게).
- 화면 디자인 변경. Phlex 피드의 구성과 순서를 그대로 옮기고, 토큰과 접근성만 DESIGN.md를 따른다.
- 피드 타임라인 규칙(`Feeds::Timeline`) 변경.

**반목표 (기술적으로 동작해도 실패로 본다)**
- 글 작성 API가 지금보다 느슨해지는 것: 로그인 없이 작성, 시간당 20건(scope `posts`) 레이트리밋 빠짐, 답글 멘션 자동 삽입 누락, 볼 수 없는 부모에 답글 허용.
- 작성창에 쓰던 내용이 블로그로 넘어가는 도중 사라지는 것(지금은 캐시 쓰기 실패 시 알림을 띄운다).
- 무한 스크롤이 같은 페이지를 두 번 붙이거나 끝없이 요청하는 것.

## 지금의 동작 (기준)

### 피드 화면 — `FeedController#show`, `Views::Activities::Feed`
- 로그인 필수. `authorize Fedipub::Activity, policy_class: Fedipub::Client::ActivityPolicy`.
- `pagy(:countless, Feeds::Timeline.posts_for(current_user), limit: 20)`, 좋아요·부스트 여부와 부스트한 사람(`Feeds::Timeline.boosters_for`)을 한 번에 구한다.
- 구성(폭 `max-w-2xl`): 1페이지에만 작성창(`Components::Posts::PostForm`) → 글 목록(`PostCard(post:, liked:, boosted:, booster:)`, 간격 `space-y-4`) → 다음 페이지가 있으면 turbo frame(`infinite-scroll` Stimulus, 미리 불러오기 여백 640px)이 "불러오는 중"(`activities.feed.loading`)을 보여 주며 다음 페이지를 붙인다.
- 글이 없으면 카드 하나에 `activities.feed.empty`.
- 제목 `activities.feed.title`.
- 카드의 "답글" 버튼(`feed-reply` Stimulus)은 맨 위 작성창을 답글 모드로 바꾼다: 배너에 "답글 중"(`posts.post_form.replying_to`): 작성자 이름, 본문 앞 120자 미리보기, "취소" 버튼. 작성창으로 스크롤하고 포커스한다. 제출 버튼 문구가 `reply_submit`으로 바뀐다.

### 작성창 — `Components::Posts::PostForm`, `PostsController#create`
- lexxy 편집기(툴바·첨부 꺼짐), 글자 수 카운터 `0/1000`(`Post::MAX_BODY_LENGTH`).
- 제출 `POST /posts`: 로그인 필수, 시간당 20건(scope `posts`), `post_type=short`, `status=published`, `PostMentions.with_parent_mention`으로 부모 작성자 멘션을 넣는다. 부모 공개 여부는 검사하지 않는다.
- 성공(turbo stream): 새 글이면 목록 맨 위에 스레드로 붙이고, 답글이면 부모 카드를 다시 그리고 답글 카드를 목록 맨 위에 붙인다. 작성창은 비우고 답글 모드를 끈다. 실패하면 오류와 입력을 작성창에 되살린다.
- "블로그" 버튼: 같은 폼을 `POST /blog_posts/new`로 보낸다. 서버가 본문을 `Rails.cache`(`blog_draft:<user_id>:<key>`, 1주)에 담고 `GET /blog_posts/new?draft_key=…`로 303. 편집기가 본문을 꺼내고 캐시를 지운다. 캐시 쓰기 실패면 `posts.blog.draft_stash_failed` 알림과 빈 편집기.

### 이미 있는 것
- `GET /api/v1/feed?page=N` → `{ posts: [Post], pagination: { next_page, limit } }`. 같은 정책·타임라인·페이지 크기, `boosted_by` 포함.
- `POST /api/v1/posts` — 답글만(`parent_id` 필수). `PostReplies.create`가 부모·root 발행·미폐기, 스레드에 보이는 부모, 기사 연결 스레드의 `MAX_DEPTH`를 검사하고 멘션을 넣는다.
- SPA `PostCard`(`on_reply` 콜백), 좋아요·부스트 버튼, textarea 작성 상태 처리(`comment_form.rs`: 초안 보존, 제출 중 비활성, 401 → 로그인, 429·422 문구, 응답 불확실 문구, 문단 HTML 변환, 1000자 카운터).

## 접근 방식

**한 PR로 끝까지 자른다.** API 확장, SPA 화면, 셸 전환, Phlex 삭제를 함께 담는다. 4단계처럼 화면 단위 한 묶음이며, 문제가 생기면 이 PR만 되돌린다.

검토한 대안
- **API 확장을 앞 PR로 떼기.** 새 글 API만 따로 머지하면 쓰는 화면이 없어 운영 확인이 안 되고, 리뷰 이점도 작다(변경이 컨트롤러 분기 하나다).
- **작성창은 Rails에 남기고 목록만 옮기기.** 한 화면이 두 시스템에 나뉘고 `PostForm`·turbo stream을 지울 수 없어 목표에 어긋난다.

## 설계

### API

**`POST /api/v1/posts` — 새 글도 받는다**
- `parent_id`가 없으면 새 글, 있으면 지금 답글 경로(`PostReplies.create`) 그대로.
- 새 글: `post_type=short`, `status=published`, `published_at=now`, 멘션 처리 없음(부모가 없다). 지금 HTML `create`가 허용하던 `tag_list`는 작성창이 보내지 않으므로 받지 않는다.
- 새 글 생성 규칙은 `app/functions/`의 함수 모듈로 둔다(이름은 빌더에게).
- 인증·CSRF·레이트리밋(시간당 20건, scope `posts`, 기사 댓글·답글과 합산)·응답 형식(`201 { post }`, `422 validation_failed`, `422 invalid_parent`, `429 rate_limited`, `401`, `400 parameter_missing`)은 지금과 같다.
- bearer 토큰 요청도 지금 답글처럼 새 글을 쓸 수 있다. 같은 레이트리밋을 받고, 지금 HTML `POST /posts`도 로그인 사용자면 누구나 새 글을 쓰므로 노출 범위는 같다(설계 판단).
- 피드 답글도 이 API의 답글 경로를 쓰므로 볼 수 없는 부모는 422로 거절된다. 지금 HTML보다 엄격해지는 방향이라 그대로 둔다(설계 판단).
- 글 생성 뒤의 연합(fedipub) 전송은 모델 콜백 경로라 HTML과 같다. 빌더는 콜백이 컨트롤러가 아닌 모델에 있는지 확인한다.

**`POST /api/v1/blog_drafts` — 블로그로 넘길 본문 보관**
- 요청 `{ "body": "<p>…</p>" }`, 로그인 필수.
- 지금 `BlogPostsController#new`의 POST 분기와 같은 캐시 키·만료(1주)로 담고 `201 { "draft_key": "…" }`를 돌려준다. SPA는 `/blog_posts/new?draft_key=…`로 전체 이동한다.
- 캐시 쓰기 실패면 `503 { error: "draft_stash_failed", message }`. SPA는 메시지를 작성창에 띄우고 본문을 그대로 둔다(반목표: 내용 유실 금지).
- 캐시 쓰기·읽기 규칙(키 생성, 꺼내고 지우기)은 함수 모듈로 옮겨 API와 `BlogPostsController#new`(GET)가 함께 쓴다.
- 작성창 외에 `POST /blog_posts/new`를 보내는 곳이 없어지므로 HTML POST 분기와 `via: [:get, :post]`의 POST를 지운다. `new_blog_post_path` 헬퍼는 남는다.

rswag 스펙·swagger·`web/contract/` fixture를 함께 만든다.

### 셸·meta
- `/feed`를 `config/routes.rb` SPA 블록으로 옮긴다(`as: :feed`로 `feed_path`를 지킨다. 좋아요·블로그·계정 API 등이 쓴다).
- `SpaController#login_required_page?`에 피드를 더한다. 비로그인은 Devise가 로그인으로 보내고 돌아올 경로를 저장한다(지금과 같다).
- meta: 제목 `activities.feed.title`. 캐시하지 않는다(사용자별 화면).

### SPA 화면
- `Views::Activities::Feed`의 구성과 순서: 폭 `max-w-2xl`, 작성창 → 글 목록 → 다음 페이지 불러오기. 빈 목록이면 빈 카드.
- 글 카드는 기존 SPA `PostCard`. Rails 카드처럼 부스트한 사람 표시(`posts.post_card.boosted_by`)를 더한다. 피드 API가 `boosted_by`를 이미 낸다.
- **이어 불러오기**: 목록 끝의 감시 요소가 화면 640px 안에 들어오면 다음 페이지를 불러와 붙인다(`IntersectionObserver`, `rootMargin` 640px). 불러오는 동안 "불러오는 중", 실패하면 다시 시도 버튼. 요청 중에는 다시 부르지 않고, `next_page`가 없으면 감시를 멈춘다. 키보드·보조기기 사용자를 위해 감시 요소 안에 "더 보기" 버튼도 둔다(같은 동작).
- **목록 합치기**: 이어 붙일 때 이미 목록에 있는 글 id는 건너뛴다. 새 글을 맨 위에 넣은 뒤 offset이 밀려 다음 페이지에 같은 글이 오기 때문이다. 피드 API(offset, `next_page`)는 바꾸지 않는다(설계 판단).
- **뒤로 가기 복원**: 글 상세 등으로 갔다가 돌아오면 불러온 목록·`next_page`·스크롤 위치를 되살린다. 지금 Turbo 캐시가 해 주는 동작이고, 피드 링크가 클라이언트 이동이 되면서 흔한 경로가 된다. 앱 수명 동안 컨텍스트에 피드 상태를 보관하고, 헤더 "피드" 링크로 새로 들어오면(뒤로 가기가 아니면) 1페이지부터 다시 받는다(설계 판단).
- **작성창**: `comment_form.rs`의 상태 처리를 재사용하는 textarea, 카운터 `0/1000`, "블로그"·"게시" 버튼. Rails의 카드 모양과 순서를 따른다.
- **답글 모드**: 카드의 "답글"을 누르면 작성창이 답글 모드가 된다. 배너(`replying_to`: 작성자 이름, 본문 앞 120자 미리보기, "취소"), 제출 문구 `reply_submit`, 작성창으로 스크롤·포커스. 미리보기 텍스트는 SPA가 받은 글의 본문에서 태그를 걷어 만든다.
- **성공**: 응답 Post를 목록 맨 위에 넣고 작성창을 비우며 답글 모드를 끈다(지금 turbo prepend와 같다). 답글이면 목록에 있는 부모 카드의 답글 수를 반영한다(빌더: 부모를 다시 받아 오거나 수만 올린다).
- **실패**: 입력을 남기고 작성창에 오류를 띄운다(401 → 로그인 이동, 429·422·`invalid_parent` 문구).
- **블로그로 넘기기**: 본문을 `POST /api/v1/blog_drafts`로 보내고 받은 키로 `/blog_posts/new?draft_key=…` 전체 이동. 빈 본문이면 보관 없이 바로 이동한다(지금도 빈 작성창에서 빈 편집기가 열린다).
- 헤더 "피드" 링크와 글 상세의 "피드로 돌아가기"는 클라이언트 이동으로 바꾼다(`rel="external"` 제거, `is_spa_path`에 `/feed` 추가).

### 삭제
- `FeedController`, `Views::Activities::Feed`, `PostsController`(HTML `create`)와 `resources :posts, only: :create`.
- `Components::Posts::PostCard`·`PostForm`·`PostThread`·`ReplyForm`, `Views::Posts::CreateTurboStream`.
- 좋아요·부스트 HTML 토글: `LikesController`·`BoostsController`, `Views::Likes/Boosts::ToggleTurboStream`, `Components::Likes::Button`·`Components::Boosts::Button`, HTML `articles/:id/like|boost`·`posts/:id/like|boost` 라우트. `Components::Articles::Article`은 이미 아무도 쓰지 않으므로 함께 지운다. (`resources :articles, only: :show`가 다른 헬퍼를 지키는지 빌더가 확인한다.)
- Stimulus: `post_form`·`feed_reply`·`reply_form`·`infinite_scroll` 컨트롤러와 전용 CSS(`feed-scroll-*`), 이들만 쓰는 유틸.
- 관련 테스트(`test/controllers/feed_controller_test.rb` 등)와 번역 키 중 더는 쓰지 않는 것.
- 지우기 전에 각 대상을 `grep`해 다른 사용처가 없음을 확인한다. 남은 사용처가 있으면 지우지 않고 PR에 적는다.

### 라우트·문서
- AGENTS.md SPA 절의 경로 목록에 `/feed`를 더하고, "Rails에 남는 글 쪽 HTML은 피드 작성(`POST /posts`)과…" 문장을 고친다. 롤백 안내에 이 PR을 더한다.

## 테스트·검증
- API(rswag): 새 글 성공(종류·상태·멘션 없음), 빈 본문 422, 비로그인 401, CSRF, 429(답글·기사 댓글과 합산), 답글 경로 회귀. 블로그 보관: 성공 키 반환과 캐시 내용, 비로그인 401, 쓰기 실패 503, 그 키로 편집기 GET이 본문을 꺼내는지.
- 계약: fixture와 `web/tests/contract.rs` 역직렬화.
- SPA(wasm): 피드 마크업 순서와 빈 상태, 부스트한 사람 표시, 답글 모드 켜기·취소·배너 내용, 성공 시 맨 위 삽입과 작성창 초기화, 실패 시 입력 보존, 이어 불러오기(중복 요청 없음, 마지막 페이지에서 멈춤, 실패 후 다시 시도), 블로그 넘기기 실패 문구.
- 셸: `/feed` 셸 응답, 비로그인 로그인 리다이렉트, 제목 meta.
- 브라우저: 개발 서버에서 Rails 피드와 나란히 비교한 뒤 Rails 쪽을 지운다. 새 글·답글·블로그 넘기기를 로컬에서 실제로 해 본다.
- 완료 전: rspec → rails test → `bin/rake quality`, web은 `wasm-pack test --chrome`.

## 빌더에게 맡기는 것
- 새 글·블로그 보관 함수 모듈의 이름과 위치(`app/functions/` 규칙).
- 답글 성공 뒤 부모 카드 갱신 방식.
- 뒤로 가기 판별 방식(popstate 여부 등)과 피드 상태 보관 위치.
- 이어 불러오기 감시 요소의 구현(`web-sys` feature 추가 포함).
- 지울 번역 키의 정확한 목록.

## Decisions
- **피드부터 옮긴다.** — 사용자 결정: "Phlex 전부 없애는 게 목표. 피드부터 가자".
- **Rails 피드 구성 그대로(작성창 → 목록 → 자동 이어 불러오기, 답글은 맨 위 작성창 답글 모드).** (제안, 사용자 승인) — 기존 Phlex 화면 구조를 따른다는 규칙.
- **작성창은 textarea + 카운터.** (제안, 사용자 승인) — lexxy는 `web/` 바깥 JS라 쓸 수 없고, 지금도 툴바가 꺼져 있다.
- **`POST /api/v1/posts`가 새 글도 받는다.** (제안, 사용자 승인) — 멘션·레이트리밋 규칙은 그대로.
- **블로그로 넘기기는 `POST /api/v1/blog_drafts` + `draft_key`.** (제안, 사용자 승인) — 셸에 CSRF 토큰이 없어 Rails 폼 POST를 쓸 수 없다. 블로그 편집기는 Rails에 남는다.
- **Rails 글 컴포넌트·turbo stream·HTML 좋아요/부스트 토글·피드 Stimulus를 지운다.** (제안, 사용자 승인) — 지우기 전 grep 확인.
- **정적 페이지는 별도 PR.** (제안, 사용자 승인)
- **빌더 점검에서 나온 세 가지 판단(bearer 새 글 허용, id 중복 건너뛰기·API 유지, 뒤로 가기 복원)** — 설계 판단, 사용자 검토 대상.
