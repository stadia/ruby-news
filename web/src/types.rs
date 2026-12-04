//! API 계약(`swagger/v1/swagger.yaml`) 응답 타입. 계약에 없는 필드는 무시한다.

use serde::Deserialize;

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Article {
    pub slug: String,
    /// 원제.
    pub title: Option<String>,
    /// 현재 로케일의 표시 제목(백엔드가 번역·원제 폴백을 정한다).
    pub display_title: String,
    pub author_name: Option<String>,
    /// 출처 사이트 주소. http(s)일 때만 값이 있다.
    pub author_url: Option<String>,
    pub url: Option<String>,
    pub host: Option<String>,
    pub likers_count: u32,
    pub posts_count: u32,
    pub boosts_count: u32,
    pub published_at: Option<String>,
    pub created_at: String,
    pub summary_key: Option<Vec<String>>,
    pub tags: Vec<String>,
    pub liked: bool,
    pub boosted: bool,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct ArticleDetail {
    #[serde(flatten)]
    pub base: Article,
    pub introduction: Option<String>,
    pub body_html: Option<String>,
    pub conclusion: Option<String>,
    /// 히어로(1200w) 변형.
    pub thumbnail_url: Option<String>,
    /// 카드(600w) 변형. srcset에 함께 쓴다.
    pub thumbnail_card_url: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Pagination {
    pub next_page: Option<String>,
    pub limit: u32,
    /// 페이지네이션 전 전체 기사 수.
    pub count: u32,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct ArticlesPage {
    pub articles: Vec<Article>,
    pub pagination: Pagination,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct ArticleEnvelope {
    pub article: ArticleDetail,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct SimilarArticles {
    pub articles: Vec<Article>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Comment {
    pub id: u64,
    pub body_html: String,
    pub created_at: String,
    /// 계약 필드. 댓글 카드 화면에서는 사용하지 않는다.
    pub likes_count: u32,
    /// 계약 필드. 댓글 카드 화면에서는 사용하지 않는다.
    pub liked: bool,
    pub author_name: Option<String>,
    pub author_host: Option<String>,
    pub author_avatar_url: Option<String>,
    pub depth: u8,
    /// 로그인한 사용자가 쓴 댓글이면 삭제 버튼을 보인다.
    pub deletable: bool,
    /// 로그인 상태이고 답글을 달 수 있는 루트 댓글이면 답글 버튼을 보인다.
    pub replyable: bool,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Comments {
    pub posts: Vec<Comment>,
    /// 로그인 상태면 작성 폼, 아니면 로그인 안내를 보인다.
    pub can_comment: bool,
}

/// `POST /articles/:slug/posts` 응답.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct CreatedComment {
    pub post: Comment,
}

/// `DELETE /articles/:slug/posts/:id` 응답.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct DeletedComment {
    pub id: u64,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Meta {
    pub lang: String,
    pub title: String,
    pub description: Option<String>,
    pub robots: String,
    pub canonical: String,
    pub keywords: Option<String>,
    pub og: Option<OpenGraph>,
    #[serde(default)]
    pub json_ld: Vec<serde_json::Value>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct OpenGraph {
    #[serde(rename = "type")]
    pub page_type: String,
    pub image: Option<String>,
    pub published_time: Option<String>,
    pub modified_time: Option<String>,
    #[serde(default)]
    pub tag: Vec<String>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct ErrorBody {
    pub error: String,
}

/// 좋아요·부스트 생성/삭제 응답. 두 엔드포인트는 필드 이름만 다르다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct ReactionState {
    #[serde(alias = "liked", alias = "boosted")]
    pub active: bool,
    #[serde(alias = "likes_count", alias = "boosts_count")]
    pub count: u32,
}

#[derive(Clone, Debug, Deserialize, PartialEq)]
pub struct AccountLinks {
    pub feed: String,
    pub new_article: String,
    pub profile: String,
    pub settings: String,
    pub logout: String,
}

#[derive(Clone, Debug, Deserialize, PartialEq)]
pub struct AccountUser {
    pub username: String,
    #[serde(default)]
    pub name: Option<String>,
    #[serde(default)]
    pub avatar_url: Option<String>,
}

#[derive(Clone, Debug, Deserialize, PartialEq)]
pub struct Account {
    pub user: AccountUser,
    pub links: AccountLinks,
}

/// `GET /api/v1/sidebar`: 목록 화면의 태그·최근 블로그 글 사이드바.
#[derive(Clone, Debug, Deserialize, PartialEq)]
pub struct Sidebar {
    pub tags: Vec<String>,
    pub recent_blog_posts: Vec<SidebarBlogPost>,
}

#[derive(Clone, Debug, Deserialize, PartialEq)]
pub struct SidebarBlogPost {
    pub title: String,
    /// 같은 출처 상대 경로(Rails 화면).
    pub url: String,
    #[serde(default)]
    pub published_at: Option<String>,
    pub author: SidebarAuthor,
}

#[derive(Clone, Debug, Deserialize, PartialEq)]
pub struct SidebarAuthor {
    pub name: String,
    pub url: String,
    #[serde(default)]
    pub avatar_url: Option<String>,
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_like_and_boost_responses_as_one_state() {
        let like: ReactionState = serde_json::from_str(
            r#"{"likeable_type":"Article","likeable_slug":"a","liked":true,"likes_count":3}"#,
        )
        .unwrap();
        let boost: ReactionState = serde_json::from_str(
            r#"{"boostable_type":"Article","boostable_slug":"a","boosted":false,"boosts_count":0}"#,
        )
        .unwrap();
        assert_eq!(
            like,
            ReactionState {
                active: true,
                count: 3
            }
        );
        assert_eq!(
            boost,
            ReactionState {
                active: false,
                count: 0
            }
        );
    }
}
