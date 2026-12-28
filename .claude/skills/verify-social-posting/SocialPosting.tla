--------------------------- MODULE SocialPosting ---------------------------
(* 기사 한 건을 두고 SocialPostJob 실행 Runs개, 폐기(discard) 한 번, SocialDeleteJob 한 개가 *)
(* 끼어드는 모든 순서를 본다. 각 동작 위 주석이 그 동작이 옮긴 코드다.                        *)
EXTENDS Naturals, FiniteSets

CONSTANTS Runs,    \* SocialPostJob 실행 수. cron(config/recurring.yml)과 재실행을 모두 1회로 센다
          Faults   \* 이 설정에서 허용하는 사고. cfg/*.cfg 참고

NoId == 0
R == 1..Runs

VARIABLES
  pc,         \* 실행별 위치: waiting, loaded, locked, accepted, mark, done, dead
  got,        \* Mastodon 응답으로 받은 글 id
  isPosted,   \* articles.is_posted
  savedId,    \* articles.social_post_ids["mastodon_id"]
  discard,    \* none, open(UPDATE 실행, 커밋 전), committed
  deleteJob,  \* none, queued, loaded, locked, deleted, done
  deleteCopy, \* SocialDeleteJob이 읽은 mastodon_id
  live,       \* Mastodon에 떠 있는 이 기사의 글 id들
  keyId,      \* Mastodon이 이 기사의 Idempotency-Key로 기억하는 글 id
  nextId

vars == <<pc, got, isPosted, savedId, discard, deleteJob, deleteCopy, live, keyId, nextId>>

Init ==
  /\ pc = [r \in R |-> "waiting"]
  /\ got = [r \in R |-> NoId]
  /\ isPosted = FALSE
  /\ savedId = NoId
  /\ discard = "none"
  /\ deleteJob = "none"
  /\ deleteCopy = NoId
  /\ live = {}
  /\ keyId = NoId
  /\ nextId = 1

Active(r) == pc[r] \in {"loaded", "locked", "accepted", "mark"}
AnyActive == \E r \in R : Active(r)
Go(r, where) == pc' = [pc EXCEPT ![r] = where]

(* 기사 행 잠금. article.with_lock과, 커밋 전인 discard의 UPDATE가 쥔다 *)
RowIsFree ==
  /\ discard # "open"
  /\ deleteJob \notin {"locked", "deleted"}
  /\ \A r \in R : pc[r] \notin {"locked", "accepted"}

SeenDiscarded == discard = "committed"
AlreadyPosted == savedId # NoId
RememberedKey == keyId
JobAtDiscard == "none"
JobAtCommit == "queued"
AfterFailedDelete == "queued"

(* app/jobs/social_post_job.rb: Article.kept ... is_posted = false 조회와 find_each 적재 *)
JobLoadsArticle(r) ==
  /\ pc[r] = "waiting"
  /\ \A q \in R : q < r => pc[q] # "waiting"
  /\ "overlap" \in Faults \/ ~AnyActive
  /\ "discard_during_run" \in Faults \/ discard # "open"
  /\ discard # "committed"
  /\ ~isPosted
  /\ Go(r, "loaded")
  /\ UNCHANGED <<got, isPosted, savedId, discard, deleteJob, deleteCopy, live, keyId, nextId>>

(* mastodon_service.rb post_to_platform: with_lock이 행을 잠그고 다시 읽는다.                    *)
(* 폐기됐거나 이미 올렸으면 Failure를 돌려주고, SocialPostJob은 결과를 보지 않고 넘어간다        *)
JobLocksArticle(r) ==
  /\ pc[r] = "loaded"
  /\ RowIsFree
  /\ Go(r, IF SeenDiscarded \/ AlreadyPosted THEN "mark" ELSE "locked")
  /\ UNCHANGED <<got, isPosted, savedId, discard, deleteJob, deleteCopy, live, keyId, nextId>>

(* Mastodon 쪽 처리: 기억하는 키면 처음 글을 돌려주고, 아니면 새 글을 만든다 *)
MastodonHandlesPost ==
  IF RememberedKey # NoId
  THEN UNCHANGED <<live, keyId, nextId>>
  ELSE /\ live' = live \cup {nextId}
       /\ keyId' = nextId
       /\ nextId' = nextId + 1

(* platform_client.post(idempotency_key:)가 2xx를 돌려준다 *)
MastodonAcceptsPost(r) ==
  /\ pc[r] = "locked"
  /\ MastodonHandlesPost
  /\ got' = [got EXCEPT ![r] = IF RememberedKey # NoId THEN keyId ELSE nextId]
  /\ Go(r, "accepted")
  /\ UNCHANGED <<isPosted, savedId, discard, deleteJob, deleteCopy>>

(* 2xx가 아님: Failure(status). SocialPostJob은 결과를 보지 않고 is_posted로 넘어간다 *)
MastodonRejectsPost(r) ==
  /\ pc[r] = "locked"
  /\ Go(r, "mark")
  /\ UNCHANGED <<got, isPosted, savedId, discard, deleteJob, deleteCopy, live, keyId, nextId>>

(* 글은 올라갔지만 응답을 못 받음(HttpTimeouts::REQUEST 초과, 연결 끊김): 예외로 작업이 끝난다 *)
PostResponseIsLost(r) ==
  /\ "lost_response" \in Faults
  /\ pc[r] = "locked"
  /\ MastodonHandlesPost
  /\ Go(r, "dead")
  /\ UNCHANGED <<got, isPosted, savedId, discard, deleteJob, deleteCopy>>

(* Mastodon은 Idempotency-Key를 1시간만 기억한다 *)
KeyExpires ==
  /\ "key_expires" \in Faults
  /\ ~AnyActive
  /\ keyId # NoId
  /\ keyId' = NoId
  /\ UNCHANGED <<pc, got, isPosted, savedId, discard, deleteJob, deleteCopy, live, nextId>>

(* article.update(mastodon_id:)와 with_lock의 커밋 *)
JobSavesMastodonId(r) ==
  /\ pc[r] = "accepted"
  /\ savedId' = got[r]
  /\ Go(r, "mark")
  /\ UNCHANGED <<got, isPosted, discard, deleteJob, deleteCopy, live, keyId, nextId>>

(* SocialPostJob: article.update(is_posted: true) *)
JobMarksPosted(r) ==
  /\ pc[r] = "mark"
  /\ RowIsFree
  /\ isPosted' = TRUE
  /\ Go(r, "done")
  /\ UNCHANGED <<got, savedId, discard, deleteJob, deleteCopy, live, keyId, nextId>>

(* 배포로 워커가 죽거나 예외로 작업이 끝난다(잠금은 풀린다). 글을 올리고 id 저장 전에 죽는 것만 사고로 가른다 *)
JobDies(r) ==
  /\ \/ pc[r] \in {"loaded", "locked", "mark"}
     \/ pc[r] = "accepted" /\ "crash_before_save" \in Faults
  /\ Go(r, "dead")
  /\ UNCHANGED <<got, isPosted, savedId, discard, deleteJob, deleteCopy, live, keyId, nextId>>

(* Article#discard의 UPDATE. 행 잠금을 기다린다 *)
DiscardUpdatesArticle ==
  /\ discard = "none"
  /\ "discard_during_run" \in Faults \/ ~AnyActive
  /\ RowIsFree
  /\ discard' = "open"
  /\ deleteJob' = JobAtDiscard
  /\ UNCHANGED <<pc, got, isPosted, savedId, deleteCopy, live, keyId, nextId>>

(* 커밋. SocialDeleteJob은 enqueue_after_transaction_commit이라 이때 큐에 들어간다 *)
DiscardCommits ==
  /\ discard = "open"
  /\ discard' = "committed"
  /\ deleteJob' = IF deleteJob = "none" THEN JobAtCommit ELSE deleteJob
  /\ UNCHANGED <<pc, got, isPosted, savedId, deleteCopy, live, keyId, nextId>>

(* social_delete_job.rb: Article.discarded.find_by(id:). 폐기 상태가 아니면 끝난다 *)
DeleteJobLoadsArticle ==
  /\ deleteJob = "queued"
  /\ deleteJob' = IF discard = "committed" THEN "loaded" ELSE "done"
  /\ UNCHANGED <<pc, got, isPosted, savedId, discard, deleteCopy, live, keyId, nextId>>

(* mastodon_service.rb delete_from_platform: with_lock이 행을 잠그고 다시 읽는다. id가 없으면 *)
(* Failure(:no_social_id)로 끝난다. 복원은 모델에 없어 :not_discarded 갈래는 생기지 않는다    *)
DeleteJobLocksArticle ==
  /\ deleteJob = "loaded"
  /\ RowIsFree
  /\ deleteCopy' = savedId
  /\ deleteJob' = IF savedId = NoId THEN "done" ELSE "locked"
  /\ UNCHANGED <<pc, got, isPosted, savedId, discard, live, keyId, nextId>>

(* 2xx, 또는 이미 없어서 404 *)
DeleteJobRemovesPost ==
  /\ deleteJob = "locked"
  /\ live' = live \ {deleteCopy}
  /\ deleteJob' = "deleted"
  /\ UNCHANGED <<pc, got, isPosted, savedId, discard, deleteCopy, keyId, nextId>>

(* 삭제 요청 실패(DeletionFailed)나 무응답(Faraday::Error): retry_on이 다시 등록한다. *)
(* 무응답이면 글은 이미 지워졌을 수 있다                                               *)
DeleteRequestFails ==
  /\ "delete_fails" \in Faults
  /\ deleteJob = "locked"
  /\ live' \in {live, live \ {deleteCopy}}
  /\ deleteJob' = AfterFailedDelete
  /\ UNCHANGED <<pc, got, isPosted, savedId, discard, deleteCopy, keyId, nextId>>

(* article.update(mastodon_id: nil)와 with_lock의 커밋 *)
DeleteJobClearsId ==
  /\ deleteJob = "deleted"
  /\ savedId' = NoId
  /\ deleteJob' = "done"
  /\ UNCHANGED <<pc, got, isPosted, discard, deleteCopy, live, keyId, nextId>>

Idle == ~AnyActive /\ UNCHANGED vars

Next ==
  \/ \E r \in R :
       \/ JobLoadsArticle(r)
       \/ JobLocksArticle(r)
       \/ MastodonAcceptsPost(r)
       \/ MastodonRejectsPost(r)
       \/ PostResponseIsLost(r)
       \/ JobSavesMastodonId(r)
       \/ JobMarksPosted(r)
       \/ JobDies(r)
  \/ KeyExpires
  \/ DiscardUpdatesArticle
  \/ DiscardCommits
  \/ DeleteJobLoadsArticle
  \/ DeleteJobLocksArticle
  \/ DeleteJobRemovesPost
  \/ DeleteRequestFails
  \/ DeleteJobClearsId
  \/ Idle

Spec == Init /\ [][Next]_vars

(* 약속 1: 기사 하나는 Mastodon에 동시에 한 번만 떠 있다 *)
AtMostOnePost == Cardinality(live) <= 1

(* 약속 2: 기사를 폐기하고 남은 작업이 모두 끝나면 Mastodon에 그 기사의 글이 없다 *)
Settled == ~AnyActive /\ discard = "committed" /\ deleteJob = "done"
NoPostAfterDiscard == Settled => live = {}
=============================================================================
