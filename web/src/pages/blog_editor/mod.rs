//! 블로그 편집기(Rails `Views::BlogPosts::Edit`): 화면과 자동저장 상태 기계.

pub mod autosave;
pub mod page;

pub use page::{AutosaveInterval, BlogEditorPage, LeaveSaveWaitLimit, wait_for_any_leave_save};
