# API 응답 스냅샷 (#1410)

Rust 포팅 시 HTTP 상태, 계약 헤더와 **응답 값**을 비교하는 기준이다.
기존 Swagger/rswag(스키마), `web/contract/`(SPA 키/타입) 및 기존 Request Spec의
DB·Job·권한·성능 단언을 보존한다. 운영 API나 프로덕션 DB를 호출하지 않는다.

## 검증 / 갱신

PostgreSQL 테스트 DB(`ghcr.io/stadia/ra-pg:18`)와 현재 프로젝트의 테스트 환경을 사용한다.
기본 검증에서 누락/불일치는 실패하며 파일을 생성·덮어쓰지 않는다.
`CI` 또는 `GITHUB_ACTIONS`가 설정된 환경에서는 갱신을 허용하지 않는다.
`UPDATE_SNAPSHOTS=false`, `1` 등은 검증 모드다.

```sh
bundle exec rspec spec/lib/api_snapshots_spec.rb spec/lib/api_parity_spec.rb
bundle exec rspec spec/requests/api/v1
bundle exec rspec spec/requests/api/v1 --seed 1410

# 로컬에서 의도한 변경만 갱신하고 diff를 검토한다.
UPDATE_SNAPSHOTS=true bundle exec rspec spec/requests/api/v1/articles_spec.rb
git status --short --untracked-files=all -- spec/fixtures/api_snapshots
git diff -- spec/fixtures/api_snapshots
# 새 파일도 내용 검토 후 Git에 추가

bundle exec rspec
bin/rails test
bin/rake quality
bundle exec tapioca gem --verify
```

`rspec-snapshot` 2.0.3을 고정했다. 2.1/2.2는 기존 amazing_print 3.0과
의존성 요구가 충돌한다. 기본 Ruby 출력과 파일 I/O를 사용하지 않고
해당 버전의 MatchSnapshot serializer/file 프로토콜에 JSON 및 엄격한 파일 어댑터를 전달한다.
기존 젬의 글로벌 matcher hook이나 ENV 변경은 하지 않는다.

기준 JSON 166개는 PostgreSQL 18(`ghcr.io/stadia/ra-pg:18`)에서 실제 Rails 응답으로
검증·갱신했고, 서로 다른 두 seed로 갱신 없이 재검증했다.
`Gemfile.lock` 변경에 맞춰 `RUBYOPT="-r$PWD/sorbet/tapioca/skip_broken_rbs_rewrite.rb" bin/tapioca gem`으로
새 gem RBI(`rspec`, `rspec-snapshot`, `awesome_print`)를 함께 커밋한다.

## 형식 및 시나리오 추가

`spec/fixtures/api_snapshots/<method>_api_v1_<endpoint>_<scenario>.json`의 예:

```json
{
  "body": {"error": "not_found"},
  "body_kind": "json",
  "headers": {"content-type": "application/json; charset=utf-8"},
  "status": 404
}
```

- JSON 객체의 키만 재귀적으로 정렬한다. 배열 순서·값·건수·null·누락·JSON 자료형을 구분한다.
- 빈 HTTP 본문은 `body_kind: empty`, JSON null은 `body_kind: json`과 null,
  Markdown 등 비JSON 응답은 `body_kind: text`와 원문이다.
- 헤더는 소문자 이름의 Content-Type, Cache-Control, Retry-After만 저장한다. 누락과 값을 비교한다.
- 기존 테스트의 fixture·외부 서비스 stub을 사용하고, 기존 단언 이후
  `expect_api_snapshot(response, 'get_api_v1_example_success')`를 호출한다.
- fixture ERB의 상대 시각과 자동 timestamps는 캐싱될 수 있으므로 스냅샷 예제의
  트랜잭션에서 실제 값으로 고정한다. 필요한 범위에서만 시간을 고정하며 Asia/Seoul과
  한국어 기본 locale을 유지한다. 동적 ID가 필요한 홈 댓글은 테스트 전용 고정 ID를 사용한다.
- 검색 2페이지는 실제 20개 후보의 순서·건수와 1페이지 연속성을 단언한다. keyset
  cursor 값의 계약은 아직 스냅샷화하지 않고 실제 다음 페이지 요청으로 검증한다.
- 비밀 필드 원문은 저장하지 않는다. 승인한 경로만 `redact: [ [ 'refresh_token' ] ]`로
  비어 있지 않은 문자열을 [REDACTED]로 치환한다. null·누락·타입 변화는 숨기지 않는다.
  비밀이 아니어도 요청마다 무작위로 정해지는 새 글·댓글의 `slug`와 그 값이 든 `permalink`, 새 블로그 초안의 `id`(slug),
  보관 키 `draft_key`는 같은 방식으로 치환한다.
  새 글·댓글은 치환 전에 `slug` 형식과 `permalink == "/posts/<slug>"` 일치를 RSpec·HTTP 비교 양쪽에서 확인하며,
  Request Spec에서는 저장된 레코드의 `slug`와 일치하는지도 함께 단언한다.
  Authorization 헤더와 Set-Cookie는 저장하지 않으며, 헤더의 토큰·쿠키 값(쿠키 이름과 무관하게
  모든 비-빈 값)이 본문에 복제되면 거부한다. 해당 토큰 존재/형식/세션 인증은 별도 단언한다.
  422 `validation_failed` 응답(`error`·`fields`·`messages`)의 허용된 `fields` 키(`password`,
  `password_confirmation`, `current_password`, `reset_password_token`) 아래 명시적으로 허용한
  공개 오류 문구 배열만 키 이름 검사 예외로 두며, 임의 문자열이나 다른 상태·구조는 거부한다.
  예상치 못한 민감 필드, 서명 URL 또는 알려진 토큰의 반복 노출은 거부한다.
  일반 문자열의 임의 비밀을 탐지할 수 있는 완전한 DLP는 아니므로 합성 fixture만 사용하고,
  새 시나리오의 본문을 검토한다.
- 불일치 시 원문 diff를 출력하지 않고 스냅샷 파일명과 불일치 범주(`status`, `headers`,
  `body_kind`, `body`)만 알린다. 로컬에서 명시적으로 갱신 후 파일 diff를 검토한다.
  CI는 `git status --porcelain --untracked-files=all`로 추적/미추적 파일 드리프트를 검사한다.

## HTTP로 띄운 서버와 비교

`bin/api-parity`는 요청 파일을 로컬 테스트 서버(`127.0.0.1`, `localhost`, `[::1]`)에 보내고 응답을 스냅샷과 비교한다.
Rails를 부팅하지 않으므로 Rails와 Rust 구현에 똑같이 쓸 수 있다. 비로컬 호스트는 시작 단계에서 거부한다.

```sh
PARITY_DB=postgres://postgres:postgres@localhost:5432/ra-news_parity_test
TEST_DATABASE_URL="$PARITY_DB" RAILS_ENV=test bin/rails db:create:primary db:schema:load:primary  # 최초 1회

PARITY_DATABASE_URL="$PARITY_DB" bin/api-parity-rails                                          # 조건을 맞춘 Rails를 띄워 전체 검사 (CI와 같음)
PARITY_DATABASE_URL="$PARITY_DB" bin/api-parity http://127.0.0.1:3000                          # 이미 떠 있는 서버를 검사
PARITY_DATABASE_URL="$PARITY_DB" bin/api-parity http://127.0.0.1:3000 get_api_v1_home_empty    # 하나만
```

- 종료 코드: 모두 통과 0, 하나라도 불일치·접속 실패·파일 누락·잠금 충돌 1, 잘못된 인자(비로컬 URL·비전용 DB 등) 2.
- 비교와 민감정보 규칙은 RSpec과 같은 `ApiSnapshots.verify!`를 쓴다. 불일치 시 범주만 출력하고,
  `UPDATE_SNAPSHOTS`와 무관하게 스냅샷을 쓰지 않는다. 리다이렉트는 따라가지 않는다.
- **`PARITY_DATABASE_URL`의 DB는 시나리오마다 전부 비워진다.** DB 이름이 `_parity_test`로 끝나고
  호스트와 실제 연결된 IP가 모두 루프백(`127.0.0.1`, `::1`, `localhost`)일 때만 동작한다.
  일반 테스트 DB(`ra-news_test`)는 거부되며, 실행 중에는 PostgreSQL 세션 advisory lock으로
  동시 실행이 같은 parity DB를 덮어쓰지 못하게 막는다. 일반 RSpec의 자식 CLI 테스트는
  `PARITY_DATABASE_URL`을 명시적으로 비워 셸 환경 변수가 섞이지 않게 격리한다.
  값이 없으면 DB와 외부 응답을 준비하지 않고 부수 효과도 비교하지 않는다.
- `spec/fixtures/api_effects/`에 같은 이름의 파일이 있는 시나리오는 DB 변경·Job 등록·메일 발송도 비교한다. 쓰기 API별 부수 효과 목록과
  다른 구현의 인증 조건은 [api-side-effects.md](api-side-effects.md)에 있다.

### 비교 대상 서버가 맞출 조건

Rails는 `spec/support/api_parity_rails.rb`가 맞춘다. 다른 구현은 같은 조건을 자기 방식으로 맞춘다.

| 조건 | 값 |
|---|---|
| DB | `PARITY_DATABASE_URL`과 같은 parity 전용 DB(`*_parity_test`) |
| 현재 시각 | `2026-11-29T12:00:00+09:00`에 고정. 홈의 48시간·24시간 창과 목록의 최근 기사 제외가 현재 시각에 의존하고, 스냅샷에 절대 시각이 있어 데이터를 실행 시각에 맞출 수 없다 |
| 임베딩 | Gemini API 주소를 `http://127.0.0.1:3944/gemini`로 바꾼다 |
| 외부 페이지 | URL 검사 후 `http://127.0.0.1:3944/external?url=<원래 URL>`로 요청한다 |
| Job | 실행하지 않고, 등록할 때마다 응답 전에 `POST http://127.0.0.1:3944/jobs`로 알린다([형식](api-side-effects.md#비교-방법)) |
| 메일 | 실제 발송하지 않고, 발송할 때마다 응답 전에 `POST http://127.0.0.1:3944/mails`로 종류(`template`)와 받는 사람(`to`)만 알린다([형식](api-side-effects.md#비교-방법)) |
| CSRF·오류 화면 | 운영과 같게 켠다 |
| 재설정 토큰 키 | Rails `secret_key_base`를 `api-parity-secret-key-base-for-tests-only`로 둔다. Devise의 재설정 토큰 digest가 이 값에 묶이고 `reset_password_token.sql`에 그 digest가 있다 |
| 의미 검색 후보 수 | 운영 값 100 (Rails test 환경은 10) |

`127.0.0.1:3944`는 `bin/api-parity`가 실행하는 동안 띄우는 가짜 외부 서버다(`spec/support/api_parity_upstream.rb`,
포트는 `PARITY_UPSTREAM_PORT`). 정해 둔 요청 외에는 502로 답한다.
`bin/api-parity-rails`는 Rails 부팅 전에 `PARITY_DATABASE_URL`을 검증하고 Ruby 소켓 계층(`TCPSocket.open`/`new`,
`Socket.tcp`)에서 루프백 외 TCP 연결을 차단한다(네이티브 C 라이브러리 직접 호출은 OS 네트워크 격리 대상이며,
PostgreSQL 접속은 루프백 주소 검증으로 제한한다).

### 요청 형식

`spec/fixtures/api_requests/<시나리오>.json`에 스냅샷과 같은 이름으로 둔다. 응답 스냅샷에 합치지 않아
기존 스냅샷을 다시 만들 필요가 없다.

```json
{
  "method": "POST",
  "path": "/api/v1/articles",
  "headers": {"accept": "application/json", "content-type": "application/json"},
  "auth": "bearer",
  "body": "{\"article\":{\"url\":\"https://example.com/new-article\"}}"
}
```

| 항목 | 필수 | 설명 |
|---|---|---|
| `method`, `path`, `headers` | 예 | `method`는 허용 HTTP 메서드, `path`는 `/api/v1/`로 시작하는 경로(인코딩된 쿼리 포함, 공백·CR/LF 불가), `headers`는 문자열 맵(CR/LF 불가) |
| `body` | 아니요 | 본문 원문 문자열. 깨진 JSON도 보내야 해서 객체로 두지 않는다 |
| `auth` | 아니요 | `session`(쿠키) 또는 `bearer`(JWT). 도구가 fixture 사용자 john으로 로그인하며 빈 토큰·쿠키는 실패 처리한다 |
| `state` | 아니요 | `base.sql` 다음에 차례로 넣을 `spec/fixtures/api_states/<이름>.sql` 목록 |
| `redact` | 아니요 | spec의 `redact:`와 같은 마스킹 경로 |
| `expect_headers` | 아니요 | 응답 헤더의 원문 없는 계약 검증(`present`, `absent`, `bearer`). 예: 세션 로그인의 `authorization: absent`, `set-cookie: present` |

- 시나리오명, 요청 JSON 구조·타입·허용 값, 최종 URI 출처(scheme·host·port 및 `/api/v1/`), 상태 SQL 파일 존재 여부를
  DB 초기화와 네트워크 호출 전에 모두 검증한다. 오류가 있으면 원문 없이 고정 오류 범주만 출력하고 남은 시나리오를 계속 검사한다.
- 요청 파일이 있는 시나리오는 `expect_api_snapshot`이 spec의 실제 요청(메서드·경로·계약 헤더 `accept`/`content-type`/`accept-language` 및
  요청 파일 선언 헤더의 양방향 일치·본문·Bearer 여부)과 `expect_headers` 계약을 함께 검사한다. 전송 계층 기본 헤더(`host`, `user-agent` 등)는 제외한다.
- 응답에 요청 호스트가 들어가는 API(`meta`의 canonical 등)는 `headers`에 `host`를 적는다.
  `get_api_v1_meta_article`의 canonical 기준 스킴은 `http://`이므로, HTTPS로 띄운 서버가 `https://` canonical을
  반환하면 의도대로 본문 불일치가 발생한다.
- 새 시나리오의 spec은 데이터를 따로 만들지 않고 `before { load_api_state('<시나리오>') }`로 요청 파일의 `state`를
  불러온다. 상태 SQL의 id가 fixture와 같아 `articles(:ruby_article)` 같은 접근자를 그대로 쓸 수 있다.
  `load_api_state`는 실행 전에 `Rails.env.test?`, 로컬 `_test` DB 연결, 열린 테스트 트랜잭션을 확인한다.
- 상태 SQL은 YAML fixture와 따로 관리하며, HTTP 비교는 YAML fixture와 SQL을 직접 대조하지 않는다.
  스키마나 직렬화가 바뀌어 상태 SQL·응답 스냅샷과 어긋나면 CI의 `Check API parity over HTTP`(전체 + 쓰기·인증 시나리오 역순)가 실패한다.

### HTTP 비교 범위

스냅샷 166개 중 157개를 HTTP로 비교한다. 새 스냅샷에는 요청 파일도 함께 추가한다.
빠지면 `spec/lib/api_parity_spec.rb`가 실패한다. 제외한 9개는 RSpec에서만 검증한다.

| 제외한 시나리오 | 이유 |
|---|---|
| `get_api_v1_sidebar_internal_error` | 내부 예외를 강제로 일으킨 응답이라 HTTP 요청만으로 만들 수 없다 |
| `post_api_v1_auth_login_rate_limited`, `post_api_v1_auth_signup_rate_limited`, `post_api_v1_articles_rate_limited` | 횟수 카운터가 서버 내부 저장소에 있어 구현마다 다르고, DB 초기화로 되돌릴 수 없어 반복 실행 결과가 달라진다 |
| `get_api_v1_auth_oauth_signup_success`, `post_api_v1_auth_oauth_signup_created`, `post_api_v1_auth_oauth_signup_invalid` | 외부 OAuth 로그인을 마친 콜백이 세션을 먼저 만들어야 해서 요청 하나로 재현할 수 없다 |
| `get_api_v1_blog_drafts_key_success` | 보관한 본문이 DB가 아니라 서버 캐시에 있어 상태 SQL로 만들 수 없다 |
| `post_api_v1_blog_drafts_stash_failed` | 캐시 쓰기 실패를 강제로 일으킨 응답이라 HTTP 요청만으로 만들 수 없다 |

## 도입 범위 및 후속 작업

초기 적용: 기사 목록·상세·미존재·등록 201/200/422·검색 순위 및 2페이지/범위 밖,
홈 비로그인·로그인·댓글·빈 목록, 로그인 토큰/세션·실패·레이트리밋·로그아웃,
Rack/Rails 오류(잘못된 JSON·CSRF·404·500·HEAD).

#1445에서는 공개 대표 사례(비로그인 읽기 API 11개의 성공·오류 응답과 검색 400)를 스냅샷에 추가했다.
로그인 상태에 따른 `liked`·`owned`·`deletable` 및 본인 초안 접근 같은 인증별 차이는 기존 단언으로 검증한다.

#1446에서 인증·계정 API 10개와 로그인 상태의 로그아웃 204를 더했다. 적용하지 않은 응답은 다음과 같다.

- 429: 가입·재설정·확인·계정 API가 같은 메서드(`render_auth_rate_limited`)로 답해 가입 하나만 남긴다.
- `PATCH /api/v1/account` 401: RSpec은 CSRF 검사가 꺼져 있어 401이지만, 운영에서는 인증 없는 multipart 요청이
  CSRF 검사에서 먼저 거부된다. 실제와 다른 기준을 남기지 않도록 기존 단언으로만 검증한다.
- 같은 상태 코드의 다른 사유(아바타·locale·새 비밀번호 검증 실패, 미확인 계정의 재설정 등)와 토큰 재사용 거부,
  세션 유지는 기존 단언으로 검증한다.

#1447에서 글·댓글·좋아요·부스트 쓰기 API 12개와 `POST /api/v1/articles`의 400·401·429를 더했다.
새 글의 id는 상태를 넣을 때 시퀀스를 처음부터 다시 세어 1로 정해진다. 적용하지 않은 응답은 다음과 같다.

- `DELETE` 6개의 401: RSpec은 CSRF 검사가 꺼져 있어 401이지만, 운영에서는 Content-Type도 Bearer 토큰도 없는
  요청이 CSRF 검사에서 먼저 422로 거부된다(`delete_api_v1_articles_slug_like_invalid_csrf`와 같은 응답).
- 글·댓글 작성의 429: 기사 등록과 같은 메서드(`render_rate_limit_error`)로 답해 기사 등록 하나만 남긴다.
- 같은 상태 코드의 다른 사유(다른 기사의 댓글·삭제된 부모에 단 답글, 중간 초안, 깊이 제한, 남의 초안 블로그 등)는 기존 단언으로 검증한다.

#1448에서 블로그 관리 API 10개와 피드·팔로우·본인 전용 탭 API 6개를 더했다. 적용하지 않은 응답은 다음과 같다.

- `POST /api/v1/blog_posts`의 422: 빈 제목을 서버가 채워 실제 요청으로는 닿지 않는다. 같은 형식(`validation_failed`)은 저장의 422로 남긴다.
- `DELETE /api/v1/blog_posts/{slug}`, `PUT /api/v1/followings/{id}/accept`, `DELETE /api/v1/followings/{id}`의 401: #1447의 `DELETE`와 같이 운영에서는 JSON `Content-Type`과 `Bearer` 토큰이 모두 없는 요청이 CSRF 검사에서 먼저 422로 거부된다.
- 같은 상태 코드의 다른 사유(없는 slug, 빈 본문 발행, 일본어 검증 문장, 저장값으로 발행, 건 쪽의 수락 시도 등)와
  피드 첫 응답의 `next_page`, 대기·수락이 섞인 팔로워·팔로잉 목록 순서(`created_at desc, id desc`)는 기존 단언으로 검증한다.

#1462에서 발행한 블로그 글의 저장·삭제·복원·영구 삭제와 언팔로우 5개를 더했다. 응답은 초안·거절과 같고
[부수 효과](api-side-effects.md)만 다르다.

#1463에서 계정의 이메일 변경 1개를 더했다. 응답은 이름·언어 수정과 같고 `unconfirmed_email`과 확인 메일이 다르다.

다음 목록은 현재 Swagger에 있는 모든 API v1 operation과 문서화된 상태/인증을 기록한
인벤토리다. 모든 operation에 대표 시나리오를 적용했고, 적용하지 않은 상태 코드의 이유는 위에 적었다.
Swagger에 없는 Rack 오류 경로와 HEAD도 위 초기 대상에 포함한다.

| Method / endpoint | Swagger 상태 | 인증 옵션 | 적용 범위 |
|---|---|---|---|
| `GET /api/v1/account` | 200, 401 | cookie_auth / bearer_auth | 200/401 |
| `PATCH /api/v1/account` | 200, 422, 401, 429 | cookie_auth / bearer_auth | 200(이름·언어, 이메일 변경)/422(현재 비밀번호 불일치) |
| `PUT /api/v1/account/password` | 200, 422, 401, 429 | cookie_auth / bearer_auth | 200/422/401 |
| `GET /api/v1/articles` | 200 | cookie_auth / bearer_auth / anonymous | 200 첫 목록 (cursor 연속성은 별도 단언) |
| `POST /api/v1/articles` | 201, 200, 422, 400, 401, 429 | cookie_auth / bearer_auth | 201/200/422/400/401/429 |
| `GET /api/v1/articles/others` | 200 | cookie_auth / bearer_auth / anonymous | 200 |
| `GET /api/v1/articles/search` | 200, 400 | cookie_auth / bearer_auth / anonymous | 200 순위/2페이지/범위 밖, 400 |
| `GET /api/v1/articles/tag/{keyword}` | 200 | cookie_auth / bearer_auth / anonymous | 200 |
| `POST /api/v1/articles/{article_id}/boost` | 201, 401 | cookie_auth / bearer_auth | 201/401 |
| `DELETE /api/v1/articles/{article_id}/boost` | 200, 401 | cookie_auth / bearer_auth | 200 |
| `POST /api/v1/articles/{article_id}/like` | 201, 401 | cookie_auth / bearer_auth | 201/401 |
| `DELETE /api/v1/articles/{article_id}/like` | 200, 401 | cookie_auth / bearer_auth | 200, 422(CSRF) |
| `GET /api/v1/articles/{slug}` | 200, 404 | cookie_auth / bearer_auth / anonymous | 200/404 대표 |
| `GET /api/v1/articles/{slug}/markdown` | 200, 404 | cookie_auth / bearer_auth / anonymous | 200/404 |
| `POST /api/v1/articles/{slug}/posts` | 201, 422, 400, 429, 401, 404 | cookie_auth / bearer_auth | 201(댓글·답글)/422(빈 본문·답글 대상 오류)/400/401/404 |
| `GET /api/v1/articles/{slug}/posts` | 200, 404 | cookie_auth / bearer_auth / anonymous | 200(댓글·답글)/404 |
| `DELETE /api/v1/articles/{slug}/posts/{id}` | 200, 404, 403, 401 | cookie_auth / bearer_auth | 200/403/404 |
| `GET /api/v1/articles/{slug}/similar` | 200, 404 | cookie_auth / bearer_auth / anonymous | 200/404 |
| `POST /api/v1/auth/confirmation` | 200, 429 | anonymous | 200(미확인 계정·없는 이메일) |
| `POST /api/v1/auth/login` | 200, 401, 429 | anonymous | 200(토큰/세션)/401/429 |
| `DELETE /api/v1/auth/logout` | 204 | bearer_auth / anonymous | 204(비로그인·Bearer·세션) |
| `GET /api/v1/auth/oauth_signup` | 200, 404 | anonymous | 200/404 |
| `POST /api/v1/auth/oauth_signup` | 201, 422, 404 | anonymous | 201/422/404 |
| `POST /api/v1/auth/password` | 200, 429 | anonymous | 200(등록된 이메일·없는 이메일) |
| `PUT /api/v1/auth/password` | 200, 422, 429 | anonymous | 200/422(잘못된 토큰) |
| `POST /api/v1/auth/refresh` | 200, 401 | anonymous | 200/401 |
| `POST /api/v1/auth/signup` | 201, 422, 429 | anonymous | 201/422/429 |
| `POST /api/v1/blog_drafts` | 201, 503, 401 | cookie_auth / bearer_auth | 201/503/401 |
| `GET /api/v1/blog_drafts/{key}` | 200, 404, 401 | cookie_auth / bearer_auth | 200/404/401 |
| `GET /api/v1/blog_posts` | 200, 401 | cookie_auth / bearer_auth | 200/401 |
| `POST /api/v1/blog_posts` | 201, 422, 400, 401 | cookie_auth / bearer_auth | 201/400/401 |
| `GET /api/v1/blog_posts/{slug}` | 200, 403, 404, 401 | cookie_auth / bearer_auth | 200/403/404/401 |
| `PATCH /api/v1/blog_posts/{slug}` | 200, 422, 403, 404, 400 | cookie_auth / bearer_auth | 200/422/403/404/400 |
| `DELETE /api/v1/blog_posts/{slug}` | 200, 403, 404, 401 | cookie_auth / bearer_auth | 200/403/404 |
| `DELETE /api/v1/blog_posts/{slug}/permanent` | 200, 403, 404 | cookie_auth / bearer_auth | 200/403/404 |
| `PATCH /api/v1/blog_posts/{slug}/publish` | 200, 422, 403, 404, 400 | cookie_auth / bearer_auth | 200/422/403/404/400 |
| `PATCH /api/v1/blog_posts/{slug}/undiscard` | 200, 403, 404 | cookie_auth / bearer_auth | 200/403/404 |
| `GET /api/v1/feed` | 200, 401 | cookie_auth / bearer_auth | 200(본인 글·부스트로 오른 원격 글)/401 |
| `DELETE /api/v1/followings/{id}` | 204, 401, 403, 404 | cookie_auth / bearer_auth | 204/403/404 |
| `PUT /api/v1/followings/{id}/accept` | 200, 401, 403, 404, 422 | cookie_auth / bearer_auth | 200/403/404/422 |
| `GET /api/v1/home` | 200 | cookie_auth / bearer_auth / anonymous | 200 대표 4개 |
| `GET /api/v1/meta` | 200, 400, 404 | cookie_auth / bearer_auth / anonymous | 200(기사 경로 공개 대표 사례)/400/404. 다른 경로별 `og`·`json_ld` 구성 차이는 기존 단언으로 검증 |
| `POST /api/v1/posts` | 201, 401, 400, 422, 404, 429 | cookie_auth / bearer_auth | 201(새 글·답글)/422(빈 본문·답글 대상 오류)/400/401/404 |
| `POST /api/v1/posts/{post_id}/boost` | 201, 401 | cookie_auth / bearer_auth | 201/401 |
| `DELETE /api/v1/posts/{post_id}/boost` | 200, 401 | cookie_auth / bearer_auth | 200 |
| `POST /api/v1/posts/{post_id}/like` | 201, 401 | cookie_auth / bearer_auth | 201/401 |
| `DELETE /api/v1/posts/{post_id}/like` | 200, 401 | cookie_auth / bearer_auth | 200 |
| `GET /api/v1/posts/{slug}` | 200, 404 | cookie_auth / bearer_auth / anonymous | 200/404 |
| `DELETE /api/v1/posts/{slug}` | 200, 403, 404, 401 | cookie_auth / bearer_auth | 200/403/404 |
| `GET /api/v1/sidebar` | 200 | anonymous | 200/500 |
| `GET /api/v1/users/{username}` | 200, 404 | cookie_auth / bearer_auth / anonymous | 200/404 |
| `GET /api/v1/users/{username}/blog/{slug}` | 200, 404 | cookie_auth / bearer_auth / anonymous | 200/404 |
| `GET /api/v1/users/{username}/followers` | 200, 401, 403, 404 | cookie_auth / bearer_auth | 200/401/403/404 |
| `GET /api/v1/users/{username}/following` | 200, 401, 403, 404 | cookie_auth / bearer_auth | 200/401/403/404 |
| `GET /api/v1/users/{username}/likes` | 200, 401, 403, 404 | cookie_auth / bearer_auth | 200/401/403/404 |
| `GET /api/v1/users/{username}/{tab}` | 200, 404 | cookie_auth / bearer_auth / anonymous | 200(글·기사가 함께 나오는 `boosts`)/404. 나머지 탭은 글만 나와 기존 단언으로 검증 |
