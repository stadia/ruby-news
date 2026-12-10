//! 편집기 자동저장 상태 기계. 타이머·요청은 호출부가 맡고, 여기서는 "지금 무엇을 보낼지"만 정한다.
//!
//! 요청을 보내는 순간 dirty를 끄고, 요청 중 생긴 변경은 다음 `tick`에서 저장한다.
//! 저장 요청은 한 번에 하나만 내보낸다(생성이면 id가 없고, 갱신이면 순서가 뒤집히면 안 된다). 이 상태 기계 밖에서 나가는
//! 발행과 떠날 때의 저장은 `page.rs`가 진행 중인 요청을 기다리게 해 같은 순서를 지킨다.
//! 클라이언트가 의도적으로 취소하지는 않으므로 미리보기·발행은 `saving()`이 꺼질 때까지 기다린 뒤 진행한다.
//! 편집기 요청은 프록시 상한보다 긴 180초까지 서버 응답을 기다린다(`api::send_json_as`, #1292).
//! shortcut: 응답을 잃은 PATCH(연결 단절, 180초 초과, 프록시 타임아웃 5xx)가 서버에서 늦게 커밋되면 그 뒤 요청과의
//! 순서를 보장하지 않는다. 편집기에 머물면 다음 주기에 다시 보내므로 대개 최신 내용으로 덮이지만(떠난 뒤에는 다시 보내지 않는다),
//! 발행 직후라면 revision/409가 필요하다.

/// 편집기 상태 줄에 보일 저장 상태.
#[derive(Clone, Debug, PartialEq)]
pub enum SaveStatus {
    Idle,
    Pending,
    Saving,
    /// 서버가 돌려준 저장 시각 문구.
    Saved(String),
    Failed,
    /// 첫 생성의 결과를 알 수 없다. 편집해도 다시 보내지 않으므로 대기 중으로 바꾸지 않는다.
    Uncertain,
}

impl SaveStatus {
    /// `web/locales/*.json`의 상태 문구 키.
    pub fn message_key(&self) -> &'static str {
        match self {
            Self::Idle => "posts.blog.autosave_idle",
            Self::Pending => "posts.blog.autosave_pending",
            Self::Saving => "posts.blog.autosave_saving",
            Self::Saved(_) => "posts.blog.autosave_saved",
            Self::Failed => "posts.blog.autosave_failed",
            Self::Uncertain => "posts.blog.autosave_uncertain",
        }
    }
}

/// `tick`이 호출부에 시키는 저장 요청.
#[derive(Clone, Debug, PartialEq)]
pub enum SaveRequest {
    /// 아직 id가 없는 새 글의 첫 저장(`POST`).
    Create,
    /// 기존 글 저장(`PATCH`).
    Update { id: String },
}

/// 요청 결과. 호출부가 `finish`에 넘긴다.
#[derive(Clone, Debug, PartialEq)]
pub enum SaveOutcome {
    Created {
        id: String,
        saved_at: String,
    },
    Updated {
        saved_at: String,
    },
    /// 일시 실패(5xx 등). 다음 주기에 다시 보낸다.
    Failed,
    /// 영구 실패(401·403·404·422 등). 사용자가 다시 편집할 때까지 자동 재시도를 멈춘다.
    Rejected,
    /// 첫 생성 POST의 네트워크·디코드 오류와 프록시 타임아웃(502·504·524). 서버 커밋 여부가 불확실하므로
    /// 자동 재시도(중복 생성)를 멈춘다. 이 편집기 안에서는 풀리지 않는 상태이고, 편집해도 `Uncertain`을 유지하며
    /// 발행·미리보기는 다시 생성하지 않고 확인 방법을 안내한다(`page.rs`의 `submit`).
    UncertainCreate,
}

#[derive(Clone, Debug)]
pub struct Autosave {
    id: Option<String>,
    dirty: bool,
    creating: bool,
    in_flight: bool,
    uncertain_create: bool,
    status: SaveStatus,
}

impl Autosave {
    pub fn new(id: Option<String>, dirty: bool) -> Self {
        Self {
            id,
            dirty,
            creating: false,
            in_flight: false,
            uncertain_create: false,
            status: if dirty {
                SaveStatus::Pending
            } else {
                SaveStatus::Idle
            },
        }
    }

    pub fn id(&self) -> Option<&str> {
        self.id.as_deref()
    }

    pub fn creating(&self) -> bool {
        self.creating
    }

    /// 저장 요청이 진행 중이다(생성·갱신 모두). 미리보기·발행은 이게 꺼지길 기다린다.
    pub fn saving(&self) -> bool {
        self.in_flight
    }

    pub fn status(&self) -> &SaveStatus {
        &self.status
    }

    pub fn dirty(&self) -> bool {
        self.dirty
    }

    /// 첫 생성이 서버에 커밋됐는지 알 수 없어 저장을 막고 있다(중복 생성 방지).
    pub fn create_uncertain(&self) -> bool {
        self.id.is_none() && self.uncertain_create
    }

    pub fn mark_dirty(&mut self) {
        self.dirty = true;
        if !self.create_uncertain() {
            self.status = SaveStatus::Pending;
        }
    }

    /// 발행처럼 자동저장 밖 요청이 지금 내용을 보낸다. 실패하면 호출부가 `mark_dirty`로 되돌린다.
    /// 성공한 발행 뒤 이동할 때 떠날 때의 저장이 (첫 발행으로 바뀐) 예전 slug로 다시 보내지 않게 한다.
    pub fn sent_elsewhere(&mut self) {
        self.dirty = false;
        self.status = SaveStatus::Saving;
    }

    /// 주기마다 호출한다. 보낼 게 있으면 dirty를 끄고 요청을 돌려준다.
    pub fn tick(&mut self) -> Option<SaveRequest> {
        if !self.dirty || self.in_flight || self.create_uncertain() {
            return None;
        }
        self.dirty = false;
        self.in_flight = true;
        self.status = SaveStatus::Saving;
        match &self.id {
            None => {
                self.creating = true;
                Some(SaveRequest::Create)
            }
            Some(id) => Some(SaveRequest::Update { id: id.clone() }),
        }
    }

    /// 진행 중인 요청 하나의 결과를 받는다(요청은 한 번에 하나뿐이다).
    pub fn finish(&mut self, outcome: SaveOutcome) {
        self.in_flight = false;
        self.creating = false;
        match outcome {
            SaveOutcome::Created { id, saved_at } => {
                self.id = Some(id);
                self.uncertain_create = false;
                self.status = if self.dirty {
                    SaveStatus::Pending
                } else {
                    SaveStatus::Saved(saved_at)
                };
            }
            SaveOutcome::Updated { saved_at } => {
                self.status = if self.dirty {
                    SaveStatus::Pending
                } else {
                    SaveStatus::Saved(saved_at)
                };
            }
            // 일시 실패한 변경분은 다음 주기에 다시 보낸다.
            SaveOutcome::Failed => {
                self.dirty = true;
                self.status = SaveStatus::Failed;
            }
            // 4xx 영구 실패는 다음 편집 전까지 자동 재시도를 멈춘다.
            SaveOutcome::Rejected => {
                self.status = SaveStatus::Failed;
            }
            // 생성 응답 유실은 서버 커밋 여부가 불확실하므로 중복 POST를 막는다.
            SaveOutcome::UncertainCreate => {
                self.uncertain_create = true;
                self.status = SaveStatus::Uncertain;
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn created(id: &str) -> SaveOutcome {
        SaveOutcome::Created {
            id: id.into(),
            saved_at: "12:00".into(),
        }
    }

    fn update(id: &str) -> Option<SaveRequest> {
        Some(SaveRequest::Update { id: id.into() })
    }

    #[test]
    fn new_clean_editor_never_saves_until_dirty() {
        let mut a = Autosave::new(Some("d1".into()), false);
        assert_eq!(a.tick(), None);
        assert_eq!(a.status(), &SaveStatus::Idle);
        a.mark_dirty();
        assert_eq!(a.status(), &SaveStatus::Pending);
        assert_eq!(a.tick(), update("d1"));
        assert_eq!(a.status(), &SaveStatus::Saving);
        assert!(!a.dirty());
    }

    #[test]
    fn dirty_new_post_creates_once_while_creation_in_flight() {
        let mut a = Autosave::new(None, true);
        assert_eq!(a.status(), &SaveStatus::Pending);
        assert_eq!(a.tick(), Some(SaveRequest::Create));
        assert!(a.creating());
        a.mark_dirty();
        assert_eq!(a.tick(), None);
        a.finish(created("d1"));
        assert_eq!(a.id(), Some("d1"));
        assert!(!a.creating());
        assert_eq!(a.status(), &SaveStatus::Pending);
        assert!(a.dirty());
        assert_eq!(a.tick(), update("d1"));
    }

    #[test]
    fn update_in_flight_blocks_next_tick() {
        let mut a = Autosave::new(Some("d1".into()), true);
        assert!(!a.saving());
        assert_eq!(a.tick(), update("d1"));
        assert!(a.saving());
        a.mark_dirty();
        assert_eq!(a.tick(), None);
        a.finish(SaveOutcome::Updated {
            saved_at: "12:01".into(),
        });
        assert!(!a.saving());
        assert_eq!(a.tick(), update("d1"));
    }

    #[test]
    fn failure_restores_dirty() {
        let mut a = Autosave::new(Some("d1".into()), true);
        assert_eq!(a.tick(), update("d1"));
        a.finish(SaveOutcome::Failed);
        assert_eq!(a.status(), &SaveStatus::Failed);
        assert!(a.dirty());
        assert_eq!(a.tick(), update("d1"));
    }

    #[test]
    fn create_failure_allows_retry_create() {
        let mut a = Autosave::new(None, true);
        assert_eq!(a.tick(), Some(SaveRequest::Create));
        assert!(a.saving());
        a.finish(SaveOutcome::Failed);
        assert!(!a.creating());
        assert!(!a.saving());
        assert_eq!(a.status(), &SaveStatus::Failed);
        assert_eq!(a.tick(), Some(SaveRequest::Create));
    }

    #[test]
    fn rejected_failure_stops_retrying_until_next_edit() {
        let mut a = Autosave::new(Some("d1".into()), true);
        assert_eq!(a.tick(), update("d1"));
        a.finish(SaveOutcome::Rejected);
        assert_eq!(a.status(), &SaveStatus::Failed);
        assert!(!a.dirty());
        assert_eq!(a.tick(), None);

        a.mark_dirty();
        assert_eq!(a.tick(), update("d1"));
    }

    #[test]
    fn uncertain_create_stops_automatic_retry_to_prevent_duplicates() {
        let mut a = Autosave::new(None, true);
        assert_eq!(a.tick(), Some(SaveRequest::Create));
        a.finish(SaveOutcome::UncertainCreate);
        assert_eq!(a.status(), &SaveStatus::Uncertain);
        assert!(a.create_uncertain());
        assert_eq!(a.tick(), None);

        // 편집해도 보내지 않으므로 "저장 대기 중"으로 바꾸지 않는다.
        a.mark_dirty();
        assert_eq!(a.status(), &SaveStatus::Uncertain);
        assert_eq!(a.tick(), None);
    }

    #[test]
    fn sent_elsewhere_clears_unsaved_until_marked_dirty_again() {
        let mut a = Autosave::new(Some("d1".into()), true);
        assert_eq!(a.tick(), update("d1"));
        a.finish(SaveOutcome::Failed);
        a.sent_elsewhere();
        assert!(!a.dirty());
        assert_eq!(a.status(), &SaveStatus::Saving);
        assert_eq!(a.tick(), None);

        a.mark_dirty();
        assert_eq!(a.tick(), update("d1"));
    }

    #[test]
    fn message_keys_cover_every_status() {
        let keys = [
            SaveStatus::Idle,
            SaveStatus::Pending,
            SaveStatus::Saving,
            SaveStatus::Saved(String::new()),
            SaveStatus::Failed,
            SaveStatus::Uncertain,
        ]
        .map(|s| s.message_key());
        assert_eq!(
            keys,
            [
                "posts.blog.autosave_idle",
                "posts.blog.autosave_pending",
                "posts.blog.autosave_saving",
                "posts.blog.autosave_saved",
                "posts.blog.autosave_failed",
                "posts.blog.autosave_uncertain",
            ]
        );
    }
}
