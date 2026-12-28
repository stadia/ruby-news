---
name: verify-social-posting
description: 기사를 Mastodon에 올리고 지우는 흐름(SocialPostJob, SocialDeleteJob, MastodonService, 기사 폐기 콜백)이 "기사당 글 하나", "폐기하면 글도 사라짐"을 모든 실행 순서에서 지키는지 TLA+ 모델로 검사한다. 이 파일들이나 is_posted·mastodon_id·social_post_ids를 쓰는 코드, social_post_job의 cron, 작업 재시도·동시 실행 설정을 바꿀 때 쓴다.
---

# SNS 게시 흐름 형식 검증

## 약속

| 이름 | 약속 | 깨지면 |
|---|---|---|
| `AtMostOnePost` | 기사 하나는 Mastodon에 동시에 한 번만 떠 있다 | 팔로워가 같은 기사를 여러 번 받는다 |
| `NoPostAfterDiscard` | 기사를 폐기하고 삭제 작업까지 끝나면 Mastodon에 그 글이 없다 | 내린 기사가 바깥에 계속 남고, 앱이 다시 지우지 않는다 |

## 덮는 코드

동기화 커밋: `77519b65`

- `app/jobs/social_post_job.rb` `perform`
- `app/jobs/social_delete_job.rb` `perform`
- `app/jobs/application_job.rb` `rescue_from`, `retry_on`
- `app/services/social_media_service.rb` `call`
- `app/services/mastodon_service.rb` `post_to_platform`, `delete_from_platform`
- `app/clients/mastodon_client.rb` `post`, `delete`
- `app/clients/http_timeouts.rb` `REQUEST`
- `app/models/concerns/articles/activitypub.rb` `handle_after_discard`
- `app/models/article.rb` `after_discard` 선언
- `config/environments/production.rb` `queue_adapter`, `solid_queue.connects_to`(큐 DB가 따로라는 전제)
- `config/recurring.yml` `social_post_job`

`check.sh`는 이 파일들이 바뀌었는지만 본다. 파일 단위라 관계없는 줄이 바뀌어도 알린다. 목록에 없는 새 코드가 `is_posted`나 `mastodon_id`를 쓰기 시작하는 것은 못 잡으므로, 다음 검색은 따로 직접 돌린다:
`grep -rnE 'is_posted|mastodon_id|social_post_ids' app lib --include='*.rb'`

## 실행

저장소 루트에서 두 가지를 모두 돌린다. 모델은 Ruby를 읽지 않으므로, 코드가 실제로 그렇게 움직이는지는 재현 테스트가 본다.

```sh
.claude/skills/verify-social-posting/check.sh
bin/rails test .claude/skills/verify-social-posting/replay_test.rb
```

- `check.sh`: java 11 이상이 필요하다. TLC 1.7.4를 처음 한 번 `~/.cache/tlaplus`에 받고 체크섬을 확인한다. 몇 초면 끝난다.
- `replay_test.rb`: PostgreSQL 테스트 DB가 필요하다(`TEST_DATABASE_URL`). 외부로 요청을 보내지 않는다. `bin/rails test`의 기본 범위 밖이라 CI에서는 돌지 않는다.

| `check.sh` 종료 코드 | 뜻 |
|---|---|
| 0 | 결과가 `expected.txt`와 같고 덮는 코드도 그대로다 |
| 1 | 모델 결과가 달라졌다. 차이가 출력된다 |
| 2 | 실행하지 못했다 |
| 3 | 결과는 같지만 덮는 코드가 바뀌었다. **통과가 아니다.** 아래 "코드를 바꿨을 때"를 따른다 |

## 지금 아는 결과

`cfg/calm.cfg`(사고 없는 평상시)는 두 약속을 모두 지킨다. 나머지 설정은 사고를 하나씩만 허용하며, `FAIL`은 고쳐지지 않은 결함이다. `replay_test.rb`의 "발견" 테스트가 같은 사고를 진짜 작업에서 재현한다.

| 설정 | 허용하는 사고 | `AtMostOnePost` | `NoPostAfterDiscard` |
|---|---|---|---|
| `calm` | 없음(글 id 저장 뒤의 작업 중단, 게시 거절은 포함) | pass | pass |
| `lost_response` | Mastodon이 글을 받았지만 응답이 시간 안에 안 옴 | FAIL | FAIL |
| `crash_before_save` | 글을 올린 뒤 `mastodon_id` 저장 전에 워커가 죽음 | FAIL | FAIL |
| `overlap` | `SocialPostJob` 두 개가 겹쳐 돎 | FAIL | FAIL |
| `discard_during_run` | 게시 작업이 도는 동안 기사를 폐기함 | pass | FAIL |
| `delete_fails` | Mastodon 삭제 요청이 2xx가 아님 | pass | FAIL |

`mutant_*` 세 줄은 보호 장치(`already_posted` 검사, `Article.kept`, `SocialDeleteJob` 등록)를 하나씩 뺀 모델이다. 반드시 `FAIL`이어야 하며, `pass`가 되면 검사가 결함을 못 잡는 상태다.

## 결과 읽기

반례는 pstack `/statechart` 스킬로 읽는다. `SocialPosting.tla`와 해당 `cfg/*.cfg`를 주면 약속을 깨는 가장 짧은 순서를 보여 주고, 통과한 설정은 상태 그림을 그린다. 결과물은 저장소 밖에 쓴다.

새 `FAIL`이 진짜 버그인지는 이렇게 가른다.

1. 반례의 동작을 하나씩 `SocialPosting.tla` 주석이 가리키는 코드와 맞춘다.
2. 그 순서를 `replay_test.rb`에 테스트로 옮겨 진짜 작업에 돌린다. `FakeMastodon#after_post`가 "글은 올라갔고 아직 저장 전"인 순간이다.
3. 재현되면 버그다. 약속이나 모델을 약하게 고치지 말고 보고한다.
4. 재현되지 않으면 재현 장치부터 의심한다. 테스트는 DB 연결 하나로 순서대로 돌아서, 다른 연결에서 커밋 전 데이터가 안 보이는 상황이나 잠금 대기는 만들지 못한다. 반례의 순서와 트랜잭션 경계를 그대로 만들었는데도 재현되지 않을 때만 모델을 고친다.

## 코드를 바꿨을 때

1. 동기화 커밋부터의 diff를 읽고, 바뀐 줄마다 모델의 어느 동작이 달라지는지 정한다. DB 저장 한 번, 외부 요청 한 번이 각각 한 동작이다. 결과를 보고 맞추지 말고 코드에서 먼저 옮긴다.
2. 두 명령을 다시 돌린다.
   - "평상시" 테스트나 `calm`이 깨지면 새 버그다.
   - "발견" 테스트가 깨지면 결함이 고쳐졌을 수 있다. 모델에도 같은 수정을 옮겨 해당 줄이 `pass`가 되는지 본 뒤 `expected.txt`, 테스트 기대값, 위 표를 함께 바꾼다.
3. 보호 장치를 새로 만들었으면 `check.sh`에 그것을 뺀 mutant를 더하고 `FAIL`을 확인한다.
4. 모델이 새 커밋의 코드를 그대로 설명한다고 확인한 뒤에만 동기화 커밋을 옮긴다. 옮긴 커밋은 main에 남는 것이어야 한다(squash merge로 사라질 브랜치 커밋은 쓰지 않는다).

손대지 않고 지나간 변경이 쌓였으면 `/maintain-formal-verification-skill`로 맞춘다.

## 범위

- 기사 한 건, `SocialPostJob` 실행 2회, 폐기 1회, `SocialDeleteJob` 1회의 모든 순서를 본다. 통과는 이 범위의 모델에 대한 것이다.
- `NoPostAfterDiscard`는 삭제 작업이 끝난 상태에서만 글이 없는지 본다. 삭제 작업이 실제로 실행되고 끝난다는 것은 보장하지 않는다.
- 폐기 콜백이 큐에 넣는 시점과 커밋은 따로 본다. `enqueue_after_transaction_commit`이 false이고 큐 DB가 따로이기 때문이다.
- 보지 않는 것: Slack·Discord 전송, Twitter(게시는 꺼져 있다), 기사 복원, 큐 등록 자체의 실패, `article.update`의 검증 실패, 호출 횟수 제한(순서를 줄일 뿐 막아 주지는 않는다), 게시가 거절돼도 `is_posted`가 true가 되어 다시 올리지 않는 문제.
