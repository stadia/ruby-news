# 쓰기 API의 응답 밖 동작 (#1449)

[API 응답 스냅샷](api-snapshots.md)은 HTTP 응답만 비교한다. 이 문서는 응답에 드러나지 않는 DB 변경과 Job 등록을 비교하는 방법을 적는다.

## 비교 방법

`bin/api-parity`는 `spec/fixtures/api_effects/<시나리오>.json`이 있는 시나리오에서 응답이 스냅샷과 같은지 본 뒤 부수 효과도 비교한다.

1. DB를 비우고 상태 SQL을 넣은 뒤 로그인한다.
2. `ra_news` 스키마의 앱 테이블을 모두 읽고, 그때까지 받은 Job을 버린다. 로그인이 남긴 변경은 여기서 빠진다.
3. 요청을 보내고 테이블을 다시 읽어 추가·변경·삭제한 행을 구한다. 예상하지 않은 테이블이 바뀐 것도 불일치다.
4. 서버가 알린 Job을 더해 기준 파일과 비교한다.

비교 대상 서버는 Job을 등록할 때마다 **응답을 보내기 전에** `POST http://127.0.0.1:3944/jobs`로 알린다.
서버가 별도 프로세스이고 큐 구현이 달라도 되도록 큐 테이블을 직접 읽지 않는다. 본문은 다음과 같다.

```json
{"job": "ArticleJob", "queue": "default", "arguments": [1], "scheduled_at": null}
```

`arguments`는 Rails ActiveJob의 직렬화 형식을 따르고, 레코드는 `{"_aj_globalid": "gid://ruby-news/<모델>/<id>"}`로 적는다.
Rust가 등록한 Job을 Rails 워커가 실행하려면 이 값까지 같아야 한다. Job끼리의 등록 순서는 비교하지 않는다.

- 이름이 `token`, `password`, `secret`, `digest`, `private_key`, `public_key`, `webhook_url` 등에 해당하는 열은 값을 `[REDACTED]`로,
  UUID는 `[UUID]`로 바꿔 저장한다. null인지와 값이 바뀌었는지는 남는다.
- 불일치하면 값 없이 달라진 테이블 이름과 `jobs`만 출력한다.
- 메일, 캐시, 실제 연합 전송은 비교하지 않는다. 연합은 `fedipub_activities` 행과 `NotifyInboxJob` 등록까지 본다.

시범 적용한 시나리오는 `post_api_v1_articles_created`, `post_api_v1_articles_slug_like_created`이다.
RSpec(`spec/lib/api_effects_spec.rb`)도 같은 기준 파일로 Rails를 검사한다.

```sh
# 이름을 준 시나리오의 기준 파일을 새로 쓴다. 로컬에서만 되며, 내용을 검토한 뒤 커밋한다.
UPDATE_EFFECTS=true PARITY_DATABASE_URL="$PARITY_DB" bin/api-parity-rails post_api_v1_articles_slug_like_created
```
