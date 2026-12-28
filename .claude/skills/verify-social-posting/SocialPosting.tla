--------------------------- MODULE SocialPosting ---------------------------
(* 기사 한 건을 두고 SocialPostJob 실행 Runs개, 폐기(discard) 한 번, SocialDeleteJob 한 개가 *)
(* 끼어드는 모든 순서를 본다. 각 동작 위 주석이 그 동작이 옮긴 코드다.                        *)
EXTENDS Naturals, FiniteSets

CONSTANTS Runs,    \* SocialPostJob 실행 수. cron(config/recurring.yml)과 재실행을 모두 1회로 센다
          Faults   \* 이 설정에서 허용하는 사고. cfg/*.cfg 참고

NoId == 0
R == 1..Runs

VARIABLES
  pc,         \* 실행별 위치: waiting, loaded, accepted, mark, done, dead
  copy,       \* 실행이 메모리에 들고 있는 article.mastodon_id
  got,        \* Mastodon 응답으로 받은 글 id
  isPosted,   \* articles.is_posted
  savedId,    \* articles.social_post_ids["mastodon_id"]
  discard,    \* none, open(콜백 실행, 커밋 전), committed
  deleteJob,  \* none, queued, loaded, deleted, done
  deleteCopy, \* SocialDeleteJob이 읽은 mastodon_id
  live,       \* Mastodon에 떠 있는 이 기사의 글 id들
  nextId

vars == <<pc, copy, got, isPosted, savedId, discard, deleteJob, deleteCopy, live, nextId>>

Init ==
  /\ pc = [r \in R |-> "waiting"]
  /\ copy = [r \in R |-> NoId]
  /\ got = [r \in R |-> NoId]
  /\ isPosted = FALSE
  /\ savedId = NoId
  /\ discard = "none"
  /\ deleteJob = "none"
  /\ deleteCopy = NoId
  /\ live = {}
  /\ nextId = 1

Active(r) == pc[r] \in {"loaded", "accepted", "mark"}
AnyActive == \E r \in R : Active(r)
Go(r, where) == pc' = [pc EXCEPT ![r] = where]

IsKept == discard # "committed"
AlreadyPosted(r) == copy[r] # NoId

(* app/jobs/social_post_job.rb: Article.kept ... is_posted = false 조회와 find_each 적재 *)
JobLoadsArticle(r) ==
  /\ pc[r] = "waiting"
  /\ \A q \in R : q < r => pc[q] # "waiting"
  /\ "overlap" \in Faults \/ ~AnyActive
  /\ "discard_during_run" \in Faults \/ discard # "open"
  /\ IsKept
  /\ ~isPosted
  /\ copy' = [copy EXCEPT ![r] = savedId]
  /\ Go(r, "loaded")
  /\ UNCHANGED <<got, isPosted, savedId, discard, deleteJob, deleteCopy, live, nextId>>

(* mastodon_service.rb post_to_platform: return Failure(:already_posted). 결과는 버려지고 작업은 계속된다 *)
MastodonSkipsAlreadyPosted(r) ==
  /\ pc[r] = "loaded"
  /\ AlreadyPosted(r)
  /\ Go(r, "mark")
  /\ UNCHANGED <<copy, got, isPosted, savedId, discard, deleteJob, deleteCopy, live, nextId>>

(* platform_client.post가 2xx를 돌려준다 *)
MastodonAcceptsPost(r) ==
  /\ pc[r] = "loaded"
  /\ ~AlreadyPosted(r)
  /\ live' = live \cup {nextId}
  /\ got' = [got EXCEPT ![r] = nextId]
  /\ nextId' = nextId + 1
  /\ Go(r, "accepted")
  /\ UNCHANGED <<copy, isPosted, savedId, discard, deleteJob, deleteCopy>>

(* 2xx가 아님: Failure(status). SocialPostJob은 결과를 보지 않고 is_posted로 넘어간다 *)
MastodonRejectsPost(r) ==
  /\ pc[r] = "loaded"
  /\ ~AlreadyPosted(r)
  /\ Go(r, "mark")
  /\ UNCHANGED <<copy, got, isPosted, savedId, discard, deleteJob, deleteCopy, live, nextId>>

(* 글은 올라갔지만 응답을 못 받음(HttpTimeouts::REQUEST 초과, 연결 끊김): 예외로 작업이 끝난다 *)
PostResponseIsLost(r) ==
  /\ "lost_response" \in Faults
  /\ pc[r] = "loaded"
  /\ ~AlreadyPosted(r)
  /\ live' = live \cup {nextId}
  /\ nextId' = nextId + 1
  /\ Go(r, "dead")
  /\ UNCHANGED <<copy, got, isPosted, savedId, discard, deleteJob, deleteCopy>>

(* article.update(mastodon_id:) *)
JobSavesMastodonId(r) ==
  /\ pc[r] = "accepted"
  /\ savedId' = got[r]
  /\ Go(r, "mark")
  /\ UNCHANGED <<copy, got, isPosted, discard, deleteJob, deleteCopy, live, nextId>>

(* SocialPostJob: article.update(is_posted: true) *)
JobMarksPosted(r) ==
  /\ pc[r] = "mark"
  /\ isPosted' = TRUE
  /\ Go(r, "done")
  /\ UNCHANGED <<copy, got, savedId, discard, deleteJob, deleteCopy, live, nextId>>

(* 배포로 워커가 죽거나 예외로 작업이 끝난다. 글 id를 받고 저장하기 전에 죽는 것만 사고로 가른다 *)
JobDies(r) ==
  /\ \/ pc[r] \in {"loaded", "mark"}
     \/ pc[r] = "accepted" /\ "crash_before_save" \in Faults
  /\ Go(r, "dead")
  /\ UNCHANGED <<copy, got, isPosted, savedId, discard, deleteJob, deleteCopy, live, nextId>>

(* handle_after_discard: SocialDeleteJob.perform_later. discard의 트랜잭션 안에서 돌고       *)
(* enqueue_after_transaction_commit이 false이며 큐 DB가 따로라, 커밋 전에 작업이 시작될 수 있다 *)
DiscardEnqueuesDelete ==
  /\ discard = "none"
  /\ "discard_during_run" \in Faults \/ ~AnyActive
  /\ discard' = "open"
  /\ deleteJob' = "queued"
  /\ UNCHANGED <<pc, copy, got, isPosted, savedId, deleteCopy, live, nextId>>

DiscardCommits ==
  /\ discard = "open"
  /\ discard' = "committed"
  /\ UNCHANGED <<pc, copy, got, isPosted, savedId, deleteJob, deleteCopy, live, nextId>>

(* social_delete_job.rb: Article.find_by(id:) *)
DeleteJobLoadsArticle ==
  /\ deleteJob = "queued"
  /\ deleteCopy' = savedId
  /\ deleteJob' = "loaded"
  /\ UNCHANGED <<pc, copy, got, isPosted, savedId, discard, live, nextId>>

(* delete_from_platform: Failure(:no_social_id) *)
DeleteJobFindsNoId ==
  /\ deleteJob = "loaded"
  /\ deleteCopy = NoId
  /\ deleteJob' = "done"
  /\ UNCHANGED <<pc, copy, got, isPosted, savedId, discard, deleteCopy, live, nextId>>

DeleteJobRemovesPost ==
  /\ deleteJob = "loaded"
  /\ deleteCopy # NoId
  /\ live' = live \ {deleteCopy}
  /\ deleteJob' = "deleted"
  /\ UNCHANGED <<pc, copy, got, isPosted, savedId, discard, deleteCopy, nextId>>

(* 삭제 요청이 2xx가 아니면 Failure만 돌려주고 작업은 성공으로 끝난다. 재시도가 없다 *)
DeleteRequestFails ==
  /\ "delete_fails" \in Faults
  /\ deleteJob = "loaded"
  /\ deleteCopy # NoId
  /\ deleteJob' = "done"
  /\ UNCHANGED <<pc, copy, got, isPosted, savedId, discard, deleteCopy, live, nextId>>

(* article.update(mastodon_id: nil) *)
DeleteJobClearsId ==
  /\ deleteJob = "deleted"
  /\ savedId' = NoId
  /\ deleteJob' = "done"
  /\ UNCHANGED <<pc, copy, got, isPosted, discard, deleteCopy, live, nextId>>

Idle == ~AnyActive /\ UNCHANGED vars

Next ==
  \/ \E r \in R :
       \/ JobLoadsArticle(r)
       \/ MastodonSkipsAlreadyPosted(r)
       \/ MastodonAcceptsPost(r)
       \/ MastodonRejectsPost(r)
       \/ PostResponseIsLost(r)
       \/ JobSavesMastodonId(r)
       \/ JobMarksPosted(r)
       \/ JobDies(r)
  \/ DiscardEnqueuesDelete
  \/ DiscardCommits
  \/ DeleteJobLoadsArticle
  \/ DeleteJobFindsNoId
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
