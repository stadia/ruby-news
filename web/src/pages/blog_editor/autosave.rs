//! 편집기 자동저장 상태 기계. 타이머·요청은 호출부가 맡고, 여기서는 "지금 무엇을 보낼지"만 정한다.
//!
//! 요청을 보내는 순간 dirty를 끄고, 요청 중 생긴 변경은 다음 `tick`에서 저장한다.
//! 첫 저장(생성)이 끝나기 전에는 id가 없으므로 다른 저장을 내보내지 않는다.

/// 편집기 상태 줄에 보일 저장 상태.
#[derive(Clone, Debug, PartialEq)]
pub enum SaveStatus {
    Idle,
    Pending,
    Saving,
    /// 서버가 돌려준 저장 시각 문구.
    Saved(String),
    Failed,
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
        }
    }
}

/// `tick`이 호출부에 시키는 저장 요청.
#[derive(Clone, Debug, PartialEq)]
pub enum SaveRequest {
    /// 아직 id가 없는 새 글의 첫 저장(`POST`).
    Create,
    /// 기존 글 저장(`PATCH`). `ticket`은 결과를 돌려줄 때 같이 넘긴다. 이전 Update는 호출부가 취소한다.
    Update { id: String, ticket: u32 },
}

/// 요청 결과. 호출부가 `finish`에 넘긴다.
#[derive(Clone, Debug, PartialEq)]
pub enum SaveOutcome {
    Created {
        id: String,
        saved_at: String,
    },
    Updated {
        ticket: u32,
        saved_at: String,
    },
    /// 생성 실패는 `ticket`이 `None`이다.
    Failed {
        ticket: Option<u32>,
    },
    /// 호출부가 새 요청으로 바꾸려고 취소했다.
    Aborted,
}

#[derive(Clone, Debug)]
pub struct Autosave {
    id: Option<String>,
    dirty: bool,
    creating: bool,
    /// 마지막으로 내보낸 Update의 번호. 이보다 오래된 결과는 버린다.
    ticket: u32,
    status: SaveStatus,
}

impl Autosave {
    pub fn new(id: Option<String>, dirty: bool) -> Self {
        Self {
            id,
            dirty,
            creating: false,
            ticket: 0,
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

    pub fn status(&self) -> &SaveStatus {
        &self.status
    }

    pub fn dirty(&self) -> bool {
        self.dirty
    }

    pub fn mark_dirty(&mut self) {
        self.dirty = true;
        self.status = SaveStatus::Pending;
    }

    /// 주기마다 호출한다. 보낼 게 있으면 dirty를 끄고 요청을 돌려준다.
    pub fn tick(&mut self) -> Option<SaveRequest> {
        if !self.dirty || self.creating {
            return None;
        }
        self.dirty = false;
        self.status = SaveStatus::Saving;
        match &self.id {
            None => {
                self.creating = true;
                Some(SaveRequest::Create)
            }
            Some(id) => {
                self.ticket += 1;
                Some(SaveRequest::Update {
                    id: id.clone(),
                    ticket: self.ticket,
                })
            }
        }
    }

    pub fn finish(&mut self, outcome: SaveOutcome) {
        match outcome {
            SaveOutcome::Created { id, saved_at } if self.creating => {
                self.id = Some(id);
                self.creating = false;
                self.status = SaveStatus::Saved(saved_at);
            }
            SaveOutcome::Updated { ticket, saved_at } if ticket == self.ticket => {
                self.status = SaveStatus::Saved(saved_at);
            }
            SaveOutcome::Failed { ticket: None } if self.creating => {
                self.creating = false;
                self.fail();
            }
            SaveOutcome::Failed {
                ticket: Some(ticket),
            } if ticket == self.ticket => self.fail(),
            // 오래된 결과와 취소는 상태를 건드리지 않는다.
            _ => {}
        }
    }

    // 실패한 변경분은 다음 주기에 다시 보낸다.
    fn fail(&mut self) {
        self.dirty = true;
        self.status = SaveStatus::Failed;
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

    fn update(id: &str, ticket: u32) -> Option<SaveRequest> {
        Some(SaveRequest::Update {
            id: id.into(),
            ticket,
        })
    }

    #[test]
    fn new_clean_editor_never_saves_until_dirty() {
        let mut a = Autosave::new(Some("d1".into()), false);
        assert_eq!(a.tick(), None);
        assert_eq!(a.status(), &SaveStatus::Idle);
        a.mark_dirty();
        assert_eq!(a.status(), &SaveStatus::Pending);
        assert_eq!(a.tick(), update("d1", 1));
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
        assert_eq!(a.status(), &SaveStatus::Saved("12:00".into()));
        assert!(a.dirty());
        assert_eq!(a.tick(), update("d1", 1));
    }

    #[test]
    fn stale_update_result_is_ignored() {
        let mut a = Autosave::new(Some("d1".into()), true);
        assert_eq!(a.tick(), update("d1", 1));
        a.mark_dirty();
        assert_eq!(a.tick(), update("d1", 2));
        let saved = |ticket| SaveOutcome::Updated {
            ticket,
            saved_at: "12:01".into(),
        };
        a.finish(saved(1));
        assert_eq!(a.status(), &SaveStatus::Saving);
        a.finish(SaveOutcome::Failed { ticket: Some(1) });
        assert_eq!(a.status(), &SaveStatus::Saving);
        assert!(!a.dirty());
        a.finish(saved(2));
        assert_eq!(a.status(), &SaveStatus::Saved("12:01".into()));
    }

    #[test]
    fn failure_restores_dirty() {
        let mut a = Autosave::new(Some("d1".into()), true);
        assert_eq!(a.tick(), update("d1", 1));
        a.finish(SaveOutcome::Failed { ticket: Some(1) });
        assert_eq!(a.status(), &SaveStatus::Failed);
        assert!(a.dirty());
        assert_eq!(a.tick(), update("d1", 2));
    }

    #[test]
    fn create_failure_allows_retry_create() {
        let mut a = Autosave::new(None, true);
        assert_eq!(a.tick(), Some(SaveRequest::Create));
        a.finish(SaveOutcome::Failed { ticket: None });
        assert!(!a.creating());
        assert_eq!(a.status(), &SaveStatus::Failed);
        assert_eq!(a.tick(), Some(SaveRequest::Create));
    }

    #[test]
    fn aborted_is_ignored() {
        let mut a = Autosave::new(Some("d1".into()), true);
        a.tick();
        a.finish(SaveOutcome::Aborted);
        assert_eq!(a.status(), &SaveStatus::Saving);
        assert!(!a.dirty());
    }

    #[test]
    fn message_keys_cover_every_status() {
        let keys = [
            SaveStatus::Idle,
            SaveStatus::Pending,
            SaveStatus::Saving,
            SaveStatus::Saved(String::new()),
            SaveStatus::Failed,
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
            ]
        );
    }
}
