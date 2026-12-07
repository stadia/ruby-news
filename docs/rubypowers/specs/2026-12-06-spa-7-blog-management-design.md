# SPA 7단계 — 블로그 관리(목록·편집기) 설계

상태: 빌더 점검 반영, 승인 대기

## 의도
Phlex 화면 전부 제거 목표의 한 단계(순서: 정적 페이지(#1274 완료) → **블로그 관리** → 연합 → 계정·인증).
대상: `/account/blog`(내 블로그 관리 목록), `/blog_posts/new`, `/blog_posts/:id/edit`(편집기).
사용자 결정: 편집기는 **SPA 안에 lexxy를 그대로 띄운다**(새 에디터로 바꾸지 않음, Rails에 남기지 않음).

## 목표 / 비목표 / 반목표
- 목표: 세 경로를 SPA 화면으로 옮기고 `BlogPostsController`의 HTML 화면, `Views::BlogPosts::Index/Edit`, `Components::Posts::BlogEditor`, `blog_autosave` Stimulus 컨트롤러를 지운다. 글쓰기 경험(lexxy 툴바 서식, 이미지 직접 업로드, 30초 주기 자동저장, 미리보기·발행)은 지금과 같다.
- 비목표: 에디터 교체, 서식 추가, 태그 편집 UI 추가(지금도 없음), 블로그 상세 화면 변경.
- 반목표: 기존 글 본문(HTML)이 편집·저장을 거치며 달라지는 것. 자동저장이 발행·미리보기 직후 늦게 도착해 방금 보낸 내용을 덮는 것(현 컨트롤러가 막는 경합). Turbo·Stimulus가 SPA 셸에서 부팅되는 것.

## 지금 동작(옮길 대상)
- 목록: 임시저장(`draft.kept`, updated_at desc) / 발행됨(`published.kept`, published_at desc) / 휴지통(`discarded`, updated_at desc). 행 동작: 임시저장 → 편집·삭제, 발행됨 → 상세 링크·편집·삭제, 휴지통 → 복원·영구 삭제. 삭제·영구 삭제는 확인을 거친다(현재 turbo_confirm).
- 편집기: 제목 입력 + `<lexxy-editor toolbar>`(값은 `BlogBody.editor_value(body)`, `data-direct-upload-url`, `data-blob-url-template`), 상단에 자동저장 상태 문구와 미리보기·발행 버튼, 하단에 태그(없으면 문구)와 상태(임시저장/발행됨).
- 새 글은 첫 자동저장 때 생긴다(`POST` → 이후 `PATCH`). 제목이 비면 "제목 없는 초안". `?draft_key=`가 있으면 피드 작성창이 맡긴 본문을 한 번 꺼내 쓰고, 키가 만료됐으면 안내 문구.
- 자동저장: 변경이 있을 때만 30초마다. 요청 중 생긴 변경은 다음 주기에 저장. 실패하면 다시 dirty. 미리보기·발행 제출 시 타이머 중지 + 진행 중 요청 취소.
- 미리보기 = 저장 후 블로그 상세로 이동(notice "updated"). 발행 = (새 글이면 생성과 동시에) 발행 후 상세로 이동(notice "published").
- 복원·영구 삭제 후 목록으로(notice). 삭제(soft)는 지금 피드로 보내지만 목록에서 지운 경우 목록에 머무는 것이 자연스럽다(→ 결정 참조).

## 접근(검토한 셋, 사용자 선택: 1)
1. **SPA 안에서 lexxy 사용(선택)** — 서식·업로드·기존 글 호환 유지. 대가: Rust↔JS 연결, wasm 테스트에서 실제 lexxy를 못 띄움.
2. 목록만 SPA, 편집기는 Rails 유지 — 목표 미달.
3. SPA용 새 에디터 — 글쓰기 경험 변경, 기존 HTML 글 편집 경로 별도 필요.

## 결정된 것
### PR 나누기(스택)
- **PR A: 목록 + 관리 API.** `/account/blog`를 SPA로. 편집 링크는 아직 Rails 편집기로 서버 이동.
- **PR B: 편집기.** `/blog_posts/new`·`/:id/edit`를 SPA로, 편집 API, 셸의 에디터 자산, Rails 쪽 삭제.

### API (`/api/v1`, 세션 쿠키·CSRF 기존 방식, 로그인 필수)
- `GET /api/v1/blog_posts` → `{ drafts: [...], published: [...], trash: [...] }`, 각 항목 `{ id(slug), title(빈 값은 그대로, 표시 문구는 SPA가), status, published_at, updated_at, permalink(발행 글만) }`. (PR A)
- `DELETE /api/v1/blog_posts/:id`(soft discard), `PATCH /api/v1/blog_posts/:id/undiscard`, `DELETE /api/v1/blog_posts/:id/permanent`(hard destroy). 남의 글은 403, 없으면 404. 상태 조건: soft 삭제는 kept 글만, 복원과 영구 삭제는 휴지통(discarded) 글만 받고 아니면 404(사용자 결정: 영구 삭제는 휴지통 글만 — 지금 Rails는 상태 검사 없이 kept 글도 지울 수 있었다). 연합 부수효과는 지금처럼 모델 콜백이 낸다. (PR A)
- `GET /api/v1/blog_posts/:id` → 편집기 초기값 `{ id, title, body(editor_value 적용), tag_list, status, persisted: true }`. (PR B)
- `POST /api/v1/blog_posts`(초안 생성, 제목 비면 untitled), `PATCH /api/v1/blog_posts/:id`(자동저장·미리보기 저장) → `{ id, saved_at(l(..., :short)) }`; 실패 422 `{ errors }`. `PATCH /api/v1/blog_posts/:id/publish`(본문·제목 같이 받아 발행) → `{ id, permalink }`. 새 글 발행은 클라이언트가 먼저 POST로 만든 뒤 publish한다(→ 결정 참조). (PR B)
- `GET /api/v1/blog_drafts/:key` → `{ body }`(꺼내면서 지움), 없으면 404 → SPA가 만료 안내. (PR B)
- rswag 스펙·swagger 갱신, `web/contract/` 재생성.

### SPA
- 목록 화면: Phlex 구성·클래스 그대로(제목, 세 섹션, 빈 상태 문구, 행). 삭제·영구 삭제 확인은 브라우저 confirm 대신 `post_show.rs`의 페이지 내 확인 대화상자 패턴을 쓴다. 동작 후 목록을 다시 읽고 flash와 같은 문구를 상단 알림으로 띄운다.
- 편집기 화면:
  - Leptos가 `<lexxy-editor>`를 그린다(현 속성·클래스 그대로, `name`/form 없이). 값 읽기는 요소의 `value` 속성/프로퍼티, 변경 감지는 `lexxy:change`·`input` 이벤트.
  - 자동저장은 Rust로 옮긴다: 30초 주기, dirty일 때만, 요청 중 변경 재표시, 실패 시 dirty 유지, 미리보기·발행 시 타이머 중지와 진행 중 요청 취소(AbortController). 상태 문구는 기존 4종(idle/pending/saving/saved+시각/failed) 그대로.
  - 미리보기: 저장된 글은 저장 후 블로그 상세로 이동 + "updated" 문구(지금 update와 같음). 새 글은 생성 후 편집기에 머물며 주소만 `/blog_posts/:id/edit`로 바꾼다(지금 create가 edit로 리다이렉트하는 것과 같음).
- 발행 성공 후 블로그 상세로 SPA 이동 + "published" 문구.
- 생성 요청(첫 POST)은 취소하지 않는다. 미리보기·발행이 눌렸을 때 생성이 진행 중이면 끝나기를 기다려 받은 id로 이어 간다(취소하면 서버에 초안이 생겼는데 id를 모르는 중복이 생긴다). PATCH 자동저장은 지금처럼 취소한다.
  - `?draft_key=`면 시작 시 API로 본문을 받아 에디터 초기값으로 쓰고 dirty로 시작(지금 `initial_dirty`와 같음).
  - 직접 업로드 URL·blob URL 템플릿은 셸 meta(또는 API 응답)로 받는다.
- 셸: 편집기 화면 셸에서만 lexxy와 ActiveStorage를 불러온다. `config/importmap.rb`에 SPA 편집기 전용 진입점(예: `spa_editor`, lexxy + `@rails/activestorage` start만)을 두고 `javascript_importmap_tags("spa_editor")`로 넣는다. Turbo·Stimulus는 불러오지 않는다. lexxy CSS(Rails `site.css`의 `lexxy-editor.post-composer-editor` 토큰 오버라이드 포함)는 셸에 Rails 스타일시트로 넣거나 `web/style`에 사본을 둔다(→ 빌더).
- 접근 제한: 세 경로 모두 로그인 필수(`SpaController#login_required_page?`). 편집 경로는 셸이 글을 조회해 지금과 같은 결과를 낸다: 없거나 휴지통 글은 404(`set_post`), 남의 글은 피드로 리다이렉트 + alert(`authorize_owner!`). 프로필 본인 전용 탭의 `redirect_to_profile_unless_owner`와 같은 자리에 둔다. API는 남의 글 403, 없음 404이고 SPA는 404/403을 not-found로 그린다.
- 편집기 셸 head에는 `csrf_meta_tags`를 넣는다(ActiveStorage 직접 업로드가 읽는다). 편집기 셸은 로그인 전용이라 공개 캐시 대상이 아니다.

### Rails 정리(PR B)
- `BlogPostsController`의 HTML 응답(index/new/create/edit/update/publish/destroy/undiscard/destroy_permanently)과 라우트를 API로 대체 후 삭제. `edit_blog_post_path`·`new_blog_post_path`·`account_blog_path`는 SPA 블록 라우트가 정의(경로 유지).
- 삭제: `Views::BlogPosts::Index/Edit`, `Components::Posts::BlogEditor`, `app/javascript/controllers/blog_autosave_controller.js`, 해당 테스트·사용하지 않게 되는 locale 키.
- `AGENTS.md` SPA 절 갱신.

## 내가 정한 것(사용자 확인 전 제안)
- 목록에서 삭제한 뒤에는 목록에 머문다(지금은 피드로 감). 상세에서의 삭제는 이미 SPA가 처리.
- 새 글 발행은 "POST 생성 → publish" 두 요청(생성+발행 한 요청을 API에 따로 두지 않음).

- 생성 요청은 취소하지 않고 기다린다(멱등 키 API를 두지 않는다).
- 편집 셸 접근 결과는 지금 Rails 동작을 그대로 따른다(404 / 피드 리다이렉트 + alert).
- 새 글 미리보기는 지금처럼 편집기에 머문다.
- 검증: wasm 테스트는 가짜 lexxy 요소로 연결만 확인하고, 실제 lexxy(서식·이미지 업로드·자동저장·발행)는 PR B 머지 전에 사용자가 로그인 상태로 수동 확인한다(브라우저 로그인 자동화는 쓰지 않는다).

## 빌더에게 맡기는 것
- 테스트에서 lexxy를 흉내 내는 방법(가짜 custom element 등), 자동저장 타이머의 테스트용 주입.
- API 컨트롤러 이름·직렬화 세부, lexxy CSS 공급 방식.
