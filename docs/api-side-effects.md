# 쓰기 API의 응답 밖 동작 (#1449)

[API 응답 스냅샷](api-snapshots.md)은 HTTP 응답만 비교한다. 이 문서는 응답에 드러나지 않는 DB 변경, Job 등록,
메일, 연합(ActivityPub) 발송의 기준과 비교 방법, 다른 구현이 비교를 통과하기 위한 인증 조건을 적는다.

## 쓰기 API별 부수 효과

성공 응답 기준이다. HTTP 비교의 쓰기 시나리오를 모두 실행해 관찰한 DB 변경·Job에, 그 상태로는 드러나지 않는
조건부 동작을 코드에서 찾아 더했다. 401·403·404와 검증 실패(400·422)는 관찰한 시나리오에서 DB와 Job을 바꾸지 않았다.
바뀌는 행의 `updated_at`은 생략한다.

표의 "연합 `X`"는 `fedipub_activities`에 `action = X`인 행을 넣고 `Fedipub::NotifyInboxJob`(큐 `federation`)을 등록한다는 뜻이다.
실제 전송은 Job이 한다.

### 기사·좋아요·부스트

| API | DB | Job·메일·연합 |
|---|---|---|
| `POST /articles` (201) | `articles` 추가, 등록자의 `likes` 추가, `articles.likers_count`와 `fedipub_actors.likees_count` +1 | `ArticleJob`, `ArticleThumbnailJob`. `title_ko`가 없는 새 기사는 연합하지 않는다 |
| `POST /articles` (200 중복) | 없음 | 없음 |
| `POST /articles/{id}/like` | `likes` 추가, `likers_count`·`likees_count` +1 | 연합 `Like`, 썸네일이 없으면 `ArticleThumbnailJob` |
| `DELETE /articles/{id}/like` | `likes` 삭제, 두 카운터 -1 | 앞서 보낸 `Like`가 있으면 연합 `Undo` |
| `POST /articles/{id}/boost` | `boosts` 추가, `boosters_count`·`boostees_count` +1 | 연합 `Announce`, 썸네일이 없으면 `ArticleThumbnailJob` |
| `DELETE /articles/{id}/boost` | `boosts` 삭제, 두 카운터 -1 | 앞서 보낸 `Announce`가 있으면 연합 `Undo` |
| `POST`·`DELETE /posts/{id}/{like,boost}` | 기사와 같고 카운터는 `posts`에 있다 | 기사와 같고 `ArticleThumbnailJob`은 없다 |

이미 누른 좋아요·부스트를 다시 요청하면 유니크 인덱스에 걸려 기존 행을 쓰므로 새로 바뀌는 것이 없다.

### 글·댓글

| API | DB | Job·메일·연합 |
|---|---|---|
| `POST /posts` | `posts` 추가. 답글이면 조상의 `rgt`(nested set) 갱신. 기사 스레드에 단 답글이면 원글의 `article_id`를 복사해 `post_type = comment`로 저장하고 `articles.posts_count` +1 | 연합 `Create`. 다른 로컬 회원의 글에 단 답글이면 `ReplyNotificationJob`. 기사 스레드 답글이고 기사에 썸네일이 없으면 `ArticleThumbnailJob` |
| `POST /articles/{slug}/posts` | 위와 같고 항상 `articles.posts_count` +1 | 위와 같고 썸네일이 없으면 `ArticleThumbnailJob` |
| `DELETE /posts/{slug}` | 블로그 글만 `posts.deleted_at` 기록(소프트 삭제, 단문은 404) | 발행한 블로그 글이면 연합 `Delete`(초안은 연합하지 않는다) |
| `DELETE /articles/{slug}/posts/{id}` | 댓글과 그 답글을 `posts`에서 삭제, `articles.posts_count` 감소 | 삭제한 글마다 연합 `Delete` |

### 블로그

초안은 연합하지 않는다.

| API | DB | Job·메일·연합 |
|---|---|---|
| `POST /blog_posts` | `posts`에 초안 추가 | 없음 |
| `PATCH /blog_posts/{slug}` | `title`, `body` | 발행한 글이면 연합 `Update` |
| `PATCH /blog_posts/{slug}/publish` | `title`, `body`, `slug`, `status`, `published_at` | 첫 발행이면 연합 `Create` |
| `DELETE /blog_posts/{slug}` | `deleted_at` 기록 | 발행한 글이면 연합 `Delete` |
| `PATCH /blog_posts/{slug}/undiscard` | `deleted_at` 비움 | 발행한 글이면 연합 `Update`와 `Undo` |
| `DELETE /blog_posts/{slug}/permanent` | `posts` 삭제, 다른 글의 `lft`·`rgt` 갱신 | 발행한 글이면 연합 `Delete` |
| `POST /blog_drafts` | 없음. `Rails.cache`에 1주 보관 | 없음 |

### 팔로우

| API | DB | Job·메일·연합 |
|---|---|---|
| `PUT /followings/{id}/accept` | `fedipub_followings.status`. 이미 수락했으면 없음 | 연합 `Accept`(요청한 쪽에게만) |
| `DELETE /followings/{id}` | `fedipub_followings` 삭제 | 로컬 회원이 건 팔로우면 연합 `Undo` |

### 인증·계정

메일은 Job을 거치지 않고 요청 안에서 바로 보낸다(Devise의 `deliver_now`).

| API | DB | Job·메일·연합 |
|---|---|---|
| `POST /auth/login` | 토큰 로그인만 `refresh_tokens` 추가. `session_only`는 없음 | 없음 |
| `POST /auth/refresh` | 쓴 토큰의 `revoked_at` 기록, 새 `refresh_tokens` 추가(한 트랜잭션, 행 잠금) | 없음 |
| `DELETE /auth/logout` | Bearer만 `jwt_denylists` 추가, 회원의 유효한 `refresh_tokens` 전부 `revoked_at` 기록 | 로그인 상태였으면 아래 `Update` 참고 |
| `POST /auth/signup` | `users`, `fedipub_actors` 추가 | 확인 메일 |
| `POST /auth/oauth_signup` | `users`, `oauth_accounts`, `fedipub_actors` 추가(앞의 둘은 한 트랜잭션) | 제공자가 이메일을 확인하지 않았으면 확인 메일 |
| `POST /auth/confirmation` | 토큰이 없거나 만료됐으면 `confirmation_token`, `confirmation_sent_at` | 미확인 계정이면 확인 메일. 토큰을 새로 만들면 아래 `Update` 참고 |
| `POST /auth/password` | `reset_password_token`(digest), `reset_password_sent_at` | 등록된 이메일이면 재설정 메일, 아래 `Update` 참고 |
| `PUT /auth/password` | `encrypted_password`, 재설정 토큰 두 열 비움 | 아래 `Update` 참고 |
| `PATCH /account` | `users`의 바뀐 열. 이메일은 `unconfirmed_email`에 두고 확인 뒤 바꾼다. 아바타는 `active_storage_*` | 이메일을 바꾸면 새 주소로 확인 메일. 아바타를 지우면 `ActiveStorage::PurgeJob`. 아래 `Update` 참고 |
| `PUT /account/password` | `encrypted_password` | 아래 `Update` 참고 |

이미 있는 회원 행을 저장하면 바뀐 열이 없어도 연합 `Update`가 생긴다(fedipub의 `after_update`). 그래서 계정 수정·비밀번호 변경뿐 아니라
로그아웃(기억하기 정보를 지우며 저장한다), 재설정 메일 요청, 토큰을 새로 만든 확인 메일 요청에서도 `Update`가 나간다.
커밋 뒤에는 `fedipub_actors.extensions`(아바타 정보)도 맞춘다.

그 밖에 기사를 저장하면 RSS 캐시를 지우고, `slug`와 `title_ko`가 있는 기사면 `IndexNowJob`을 30초 뒤로 등록한다.
로컬 actor의 키 쌍과 `uuid`는 처음 쓸 때 만들어 저장한다.

## 비교 방법

`bin/api-parity`는 `spec/fixtures/api_effects/<시나리오>.json`이 있는 시나리오에서 응답이 스냅샷과 같은지 본 뒤 부수 효과도 비교한다.

1. DB를 비우고 상태 SQL을 넣은 뒤 로그인한다.
2. `ra_news` 스키마의 앱 테이블을 모두 읽고, 그때까지 받은 Job과 메일을 버린다. 로그인이 남긴 변경은 여기서 빠진다.
3. 요청을 보내고 테이블을 다시 읽어 추가·변경·삭제한 행을 구한다. 예상하지 않은 테이블이 바뀐 것도 불일치다.
4. 서버가 알린 Job과 메일을 더해 기준 파일과 비교한다.

비교 대상 서버는 Job을 등록할 때마다 **응답을 보내기 전에** `POST http://127.0.0.1:3944/jobs`로 알린다.
서버가 별도 프로세스이고 큐 구현이 달라도 되도록 큐 테이블을 직접 읽지 않는다. 본문은 다음과 같다.

```json
{"job": "ArticleJob", "queue": "default", "arguments": [1], "scheduled_at": null}
```

`arguments`는 Rails ActiveJob의 직렬화 형식을 따르고, 레코드는 `{"_aj_globalid": "gid://ruby-news/<모델>/<id>"}`로 적는다.
Rust가 등록한 Job을 Rails 워커가 실행하려면 이 값까지 같아야 한다. Job끼리의 등록 순서는 비교하지 않는다.

비교 대상 서버는 메일을 발송할 때마다 **응답을 보내기 전에** `POST http://127.0.0.1:3944/mails`로 알린다.
실제 메일은 발송하지 않고, 메일 본문·제목·토큰·링크 원문 없이 종류(`template`)와 받는 사람(`to`)만 보낸다.

```json
{"template": "confirmation_instructions", "to": ["newbie@example.com"]}
```

- `template`은 메일 종류(`confirmation_instructions`, `reset_password_instructions` 등)이며, `to`는 받는 사람 이메일 배열이다.
- `template`·`to` 외 키, 모르는 메일 종류(`ApiEffects::MAIL_TEMPLATES`), `@example.com`이 아닌 받는 사람은 파일 쓰기 전에 원문 없이 거부한다.
  형식이 틀리면 그 시나리오만 실패하고 나머지는 계속 검사한다.
- 메일 발송 순서와 `to` 내부 순서는 정규화하지만 발송 횟수(중복 포함)는 그대로 비교해 누락·중복 발송·잘못된 받는 사람을 검출한다.

Job과 메일 보고에는 어느 요청의 것인지 적지 않고, 비교 구간에 들어온 보고를 모두 그 시나리오의 것으로 센다.
그래서 검사하는 동안 비교 대상 서버는 비교 도구 전용으로 띄우고 다른 요청을 보내지 않는다.

DB 변경 정규화 및 보호 규칙:

- 이름이 `token`, `password`, `secret`, `digest`, `private_key`, `public_key`, `webhook_url` 등에 해당하는 열은 값을 `[REDACTED]`로,
  UUID와 JWT `jti`는 `[UUID]`로 바꿔 저장한다. null인지와 값이 바뀌었는지는 남는다. 단 `reset_password_sent_at` 같은 ISO-8601 시각 열(`*_at`)은 시각 값을 그대로 비교한다.
- 응답의 `refresh_token` 치환을 지정한 시나리오는 마스킹 전에 응답 원문의 SHA-256 hex와 새로 삽입된 `refresh_tokens.token_digest`가 일치하는지 먼저 확인한다.
- Bearer 요청이 `jwt_denylists`에 행을 추가하면 마스킹 전에 그 `jti`가 요청에 쓴 토큰의 `jti`와 같은지 확인한다.
- 요청 파일에서 무작위 `slug` 치환을 지정한 새 글 생성 시나리오는 치환 전에 응답의 `slug`와 `posts` 삽입 행의 `slug` 일치 및
  `parameterize`된 무작위 형식(소문자·숫자·`_`·`-` 최대 22자, 양끝 `-`·연속 `--` 불가)을 먼저 검증한 뒤 `[RANDOM]`으로 바꾼다.
  그 밖의 시나리오나 발행하며 바뀐 `slug`는 그대로 비교한다.
- `ApiEffects.required?`(실제 요청 JSON의 `POST`·`PUT`·`PATCH`·`DELETE` 메서드와 2xx 스냅샷 상태로 판정)에 해당하는 시나리오는 기준 파일이 없거나 이름이 바뀌어도 건너뛰지 않고 실패한다.
- 불일치하면 값 없이 달라진 테이블 이름과 `jobs`·`mails`만 출력한다.
- 캐시, 메일 본문·디자인, 실제 메일·연합 전송은 비교하지 않는다. 메일은 종류·받는 사람·발송 횟수까지, 연합은 `fedipub_activities` 행과 `NotifyInboxJob` 등록까지 본다.

인증·계정 시나리오 15개를 포함해 HTTP로 재현하는 쓰기 성공 시나리오 45개 모두에 적용했으며, 빠지면 `spec/lib/api_effects_spec.rb`가 실패한다(#1462, #1463).
바뀌는 것이 없는 `post_api_v1_articles_duplicate`, `post_api_v1_blog_drafts_created`, 미등록 이메일 요청(`post_api_v1_auth_confirmation_unknown_email`, `post_api_v1_auth_password_unknown_email`), 세션 로그인(`post_api_v1_auth_login_session`), 비로그인 로그아웃(`delete_api_v1_auth_logout_anonymous`), 연합하지 않는 초안도 그 사실을 기준으로 남긴다.
취소·언팔로우·발행한 글의 시나리오는 앞서 보낸 활동을 상태 SQL에 넣어 `Undo`·`Update`·`Delete`까지 비교한다.
RSpec(`spec/lib/api_effects_spec.rb`)은 기사·가입·로그아웃·토큰 갱신 등 대표 시나리오로 도구 자체를 검사한다.

```sh
# 이름을 준 시나리오의 기준 파일을 새로 쓴다. 로컬에서만 되며, 내용을 검토한 뒤 커밋한다.
UPDATE_EFFECTS=true PARITY_DATABASE_URL="$PARITY_DB" bin/api-parity-rails post_api_v1_articles_slug_like_created
```

## 다른 구현의 인증 조건

Rust 구현은 운영 DB와 로그인 상태를 Rails와 공유하지 않는 별도 서비스다(#1463). 서로의 JWT, refresh token, 세션 쿠키를
받지 않으며, 비밀키도 공유하지 않는다. 같은 DB를 쓰며 API를 하나씩 옮기고 프록시로 요청을 나누려던 이전 결정(#1449)은 폐기했다.
비교할 때 도구와 서버가 같은 `*_parity_test` DB에 연결하는 것은 상태를 넣고 변경을 읽기 위해서이며, 운영 구성과는 관계없다.

비교를 통과하려면 다음은 같아야 한다.

- 전달: 로그인은 `Authorization: Bearer` 응답 헤더로, 갱신은 본문의 `access_token`으로 준다. `session_only` 로그인은 쿠키만 준다.
- JWT: 만료는 발급 후 15분이고 `jti` 클레임(UUID)이 있다. 로그아웃은 그 `jti`와 `exp`를 `jwt_denylists`에 넣고, 거기 있는 토큰은 거부한다.
- refresh token: DB에는 원문의 SHA-256 hex만 `refresh_tokens.token_digest`에 저장하고 발급 후 30일에 만료한다.
  갱신은 행을 잠그고 기존 토큰 폐기와 새 토큰 발급을 한 트랜잭션에서 해, 같은 토큰이 동시에 와도 한 번만 성공한다.
  Bearer 로그아웃은 그 회원의 유효한 refresh token을 모두 폐기한다.
- 상태 SQL의 비밀번호는 bcrypt이고 재설정 토큰은 Devise digest다. 다른 형식을 쓰는 구현은 비교 전에 이 값을 자기 형식으로 바꾼다.

서명 알고리즘, 나머지 클레임, 세션 쿠키의 이름과 저장 방식은 비교하지 않으므로 구현마다 정한다.
