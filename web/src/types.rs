//! API 계약(`swagger/v1/swagger.yaml`) 응답 타입. 계약에 없는 필드는 무시한다.

use serde::Deserialize;

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Article {
    pub slug: String,
    pub title: Option<String>,
    pub title_ko: Option<String>,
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

impl Article {
    /// 목록 API에는 로케일별 표시 제목이 없어 한국어 제목, 원제 순으로 고른다.
    pub fn list_title(&self) -> &str {
        self.title_ko
            .as_deref()
            .or(self.title.as_deref())
            .unwrap_or_default()
    }

    /// 발행일이 없으면 등록일을 쓴다.
    pub fn date(&self) -> &str {
        self.published_at.as_deref().unwrap_or(&self.created_at)
    }
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct ArticleDetail {
    #[serde(flatten)]
    pub base: Article,
    pub display_title: String,
    pub introduction: Option<String>,
    pub body_html: Option<String>,
    pub conclusion: Option<String>,
    pub thumbnail_url: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Pagination {
    pub next_page: Option<String>,
    pub limit: u32,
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
    pub likes_count: u32,
    pub liked: bool,
    pub author_name: Option<String>,
    pub author_host: Option<String>,
    pub author_avatar_url: Option<String>,
    pub depth: u8,
    pub reply_url: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Comments {
    pub posts: Vec<Comment>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Meta {
    pub lang: String,
    pub title: String,
    pub description: Option<String>,
    pub robots: String,
    pub canonical: String,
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

    #[test]
    fn list_title_prefers_korean_title() {
        let mut article: Article =
            serde_json::from_str(include_str!("../contract/articles_index.json"))
                .map(|page: ArticlesPage| page.articles[0].clone())
                .unwrap();
        assert_eq!(article.list_title(), "Ruby 3.4의 놀라운 새 기능들");
        article.title_ko = None;
        assert_eq!(article.list_title(), "Ruby 3.4 새로운 기능들");
    }
}
