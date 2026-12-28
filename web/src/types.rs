//! API 계약(`swagger/v1/swagger.yaml`) 응답 타입. 계약에 없는 필드는 무시한다.

use serde::Deserialize;

use crate::config::Features;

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

/// 검색 API(`/articles/search`) 응답. 페이지 번호 방식이다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct SearchPage {
    pub articles: Vec<Article>,
    pub count: u32,
    pub page: u32,
    pub pages: u32,
    pub suggestions: Vec<String>,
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

/// `DELETE /articles/:slug/posts/:id`·`DELETE /posts/:id`(블로그) 응답.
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
    /// 홈 LCP 이미지 preload용 srcset·sizes. 없으면 preload하지 않는다.
    #[serde(default)]
    pub preload_image: Option<PreloadImage>,
    /// 프로필 화면의 `meta[name="fediverse:creator"]` 값. actor가 없으면 없다.
    #[serde(default)]
    pub fediverse_creator: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct PreloadImage {
    pub srcset: String,
    pub sizes: String,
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
    /// 서버 로케일 안내 문구(429 `rate_limited` 등, 있을 때만).
    #[serde(default)]
    pub message: Option<String>,
    /// 422 `validation_failed`의 전체 오류 문구.
    #[serde(default)]
    pub messages: Vec<String>,
    /// 인증 실패(401)의 사유(`invalid`, `unconfirmed` 등).
    #[serde(default)]
    pub reason: Option<String>,
    /// 422 `validation_failed`의 속성별 오류(`messages`와 같은 문구를 속성 이름 아래 나눈 것).
    #[serde(default)]
    pub fields: FieldErrors,
}

/// 속성 이름 → 그 속성의 오류 문구.
pub type FieldErrors = std::collections::BTreeMap<String, Vec<String>>;

/// 가입·재설정·확인 메일 API가 성공하면 내리는 이동처(`200`/`201 { redirect_to }`).
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct FormRedirect {
    pub redirect_to: String,
}

/// `GET /api/v1/auth/oauth_signup`: OAuth 콜백이 세션에 남긴 가입 정보와 제안 username.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct OauthSignupInfo {
    pub name: Option<String>,
    pub email: Option<String>,
    pub username: String,
}

/// `POST /api/v1/auth/login`(`session_only`) 응답. 사용자 정보는 새 셸이 다시 읽으므로 이동처만 쓴다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct LoginResponse {
    pub redirect_to: String,
}

/// 로그인 셸 head `meta[name=spa-oauth]`의 항목. 서버가 설정된 provider만 순서대로 내린다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct OauthProvider {
    pub provider: String,
    pub url: String,
}

/// `POST /api/v1/articles` 응답. `status`는 `created`(201) 또는 `exists`(200)다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct SubmittedArticle {
    pub slug: String,
    pub status: String,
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
}

#[derive(Clone, Debug, Deserialize, PartialEq)]
pub struct AccountUser {
    pub username: String,
    #[serde(default)]
    pub email: Option<String>,
    #[serde(default)]
    pub name: Option<String>,
    #[serde(default)]
    pub locale: Option<String>,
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

/// `GET /api/v1/home`: 홈 화면의 주요 기사·최신 기사·최근 댓글.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct HomeFeed {
    pub featured: Vec<FeaturedArticle>,
    pub articles: Vec<Article>,
    pub recent_comments: Vec<RecentComment>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct FeaturedArticle {
    #[serde(flatten)]
    pub base: Article,
    /// 히어로(1200w) 변형.
    pub thumbnail_url: Option<String>,
    /// 카드(600w) 변형.
    pub thumbnail_card_url: Option<String>,
}

/// 히어로 이미지가 차지하는 폭(데스크톱 2/3, 그 외 전체). meta preload의 `sizes`와 같다.
pub const HERO_SIZES: &str = "(min-width: 1024px) 66vw, 100vw";

/// 카드(600w)·히어로(1200w) 변형으로 srcset을 만든다. 카드 변형이 없으면 srcset을 두지 않는다.
pub fn thumbnail_srcset(card: Option<&str>, hero: &str) -> Option<String> {
    card.map(|card| format!("{card} 600w, {hero} 1200w"))
}

impl FeaturedArticle {
    /// 두 변형이 다 있을 때만 `srcset`을 만든다.
    pub fn hero_srcset(&self) -> Option<String> {
        thumbnail_srcset(
            self.thumbnail_card_url.as_deref(),
            self.thumbnail_url.as_deref()?,
        )
    }
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct RecentComment {
    pub id: u64,
    pub excerpt: String,
    pub created_at: String,
    pub author_name: Option<String>,
    pub author_host: Option<String>,
    pub author_avatar_url: Option<String>,
    /// 같은 출처 상대 경로.
    pub article_url: Option<String>,
}

/// 글(`PostSerializer`). 짧은 글·답글·블로그가 같은 모양이다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Post {
    pub id: u64,
    pub slug: String,
    pub post_type: String,
    pub status: String,
    pub created_at: String,
    pub likes_count: u32,
    pub boosts_count: u32,
    /// 직접 달린 답글 수.
    #[serde(default)]
    pub children_count: u32,
    /// 블로그 제목. 짧은 글은 없다.
    pub title: Option<String>,
    /// 스레드 깊이(root 0).
    #[serde(default)]
    pub depth: u32,
    pub parent_id: Option<u64>,
    pub published_at: Option<String>,
    pub liked: bool,
    pub boosted: bool,
    pub author_name: String,
    pub author_avatar_url: Option<String>,
    #[serde(default)]
    pub media_attachments: Vec<MediaAttachment>,
    /// 같은 출처 상대 경로(`/posts/:slug` 또는 `/@user/blog/:slug`).
    pub permalink: String,
    /// 로컬 회원이면 username.
    pub author_username: Option<String>,
    /// 회원이 없는 원격 작성자면 `/actors/:id`.
    pub author_actor_path: Option<String>,
    /// 답글이면 부모 작성자 표시 이름.
    #[serde(default)]
    pub parent_author_name: Option<String>,
    /// 서버가 정제한 본문 HTML.
    pub body_html: String,
    /// 블로그 요약.
    pub summary: Option<String>,
    pub tags: Vec<String>,
    pub article: Option<PostArticle>,
    /// 보는 사람이 작성자면 참.
    pub owned: bool,
    /// 피드에 부스트로 올라온 글이면 부스트한 사람 표시 이름. 이름이 비면 서버가 빈 문자열을 낸다(null은 부스트 아님).
    #[serde(default)]
    pub boosted_by: Option<String>,
}

impl Post {
    pub fn is_blog(&self) -> bool {
        self.post_type == "blog"
    }

    pub fn is_published(&self) -> bool {
        self.status == "published"
    }
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct PostArticle {
    pub slug: String,
    pub title: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct MediaAttachment {
    #[serde(default)]
    pub url: Option<String>,
    #[serde(default)]
    pub name: Option<String>,
}

/// `GET /posts/:slug`·`GET /users/:username/blog/:slug` 응답. `replies`는 `created_at` 순이다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct PostThread {
    pub root: Post,
    pub replies: Vec<Post>,
    pub can_reply: bool,
    /// 블로그 응답에만 있다. 경로의 slug와 다르면 주소를 이 값으로 바꾼다.
    #[serde(default)]
    pub canonical_slug: Option<String>,
}

/// `GET /blog_posts` 본인 블로그 관리 목록.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct BlogPostList {
    pub drafts: Vec<BlogPostItem>,
    pub published: Vec<BlogPostItem>,
    pub trash: Vec<BlogPostItem>,
}

/// 블로그 관리 목록의 한 행. `id`는 slug이고, `permalink`는 발행 글에만 있다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct BlogPostItem {
    pub id: String,
    pub title: String,
    pub status: String,
    pub published_at: Option<String>,
    pub updated_at: String,
    pub permalink: Option<String>,
}

/// `GET /users/:username` 프로필 카드.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Profile {
    pub username: String,
    pub name: String,
    pub avatar_url: Option<String>,
    pub followers_count: u64,
    pub following_count: u64,
    /// `@username@site_host`. actor가 없으면 없다.
    pub fediverse_handle: Option<String>,
    /// 로그인한 본인이면 참.
    pub own: bool,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct ProfileResponse {
    pub user: Profile,
}

/// 프로필 탭 목록 항목. 글 탭 셋은 `post`만, 부스트 탭은 두 종류가 섞인다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
#[serde(tag = "kind", rename_all = "lowercase")]
// 한 페이지(20건)만 잠깐 들고 있는 응답 항목이라 Box로 나눌 이득이 없다.
#[allow(clippy::large_enum_variant)]
pub enum ActivityItem {
    Article { article: Article },
    Post { post: Post },
}

/// `GET /users/:username/:tab?page=N`. 범위 밖 page는 빈 `items`다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct ActivityPage {
    pub items: Vec<ActivityItem>,
    pub page: u32,
    pub pages: u32,
    pub count: u64,
}

/// 프로필 탭(공개 탭 최대 넷 → 본인 전용 탭 셋; `config.features`에 따라 일부 비활성).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum ProfileTab {
    Posts,
    Comments,
    Blog,
    Boosts,
    Followers,
    Following,
    Likes,
}

impl ProfileTab {
    pub const ALL: [Self; 7] = [
        Self::Posts,
        Self::Comments,
        Self::Blog,
        Self::Boosts,
        Self::Followers,
        Self::Following,
        Self::Likes,
    ];

    pub fn from_segment(segment: &str) -> Option<Self> {
        Self::ALL
            .into_iter()
            .find(|tab| tab.as_segment() == segment)
    }

    pub fn as_segment(self) -> &'static str {
        match self {
            Self::Posts => "posts",
            Self::Comments => "comments",
            Self::Blog => "blog",
            Self::Boosts => "boosts",
            Self::Followers => "followers",
            Self::Following => "following",
            Self::Likes => "likes",
        }
    }

    pub fn label_key(self) -> &'static str {
        match self {
            Self::Posts => "profiles.activity_tabs.posts",
            Self::Comments => "profiles.activity_tabs.comments",
            Self::Blog => "profiles.activity_tabs.blog",
            Self::Boosts => "profiles.activity_tabs.boosts",
            Self::Followers => "profiles.activity_tabs.followers",
            Self::Following => "profiles.activity_tabs.following",
            Self::Likes => "profiles.activity_tabs.likes",
        }
    }

    /// 탭 이름은 복수, 문구 키는 단수라 명시한다.
    pub fn empty_key(self) -> &'static str {
        match self {
            Self::Posts => "profiles.post_list.empty",
            Self::Comments => "profiles.comment_list.empty",
            Self::Blog => "profiles.blog_list.empty",
            Self::Boosts => "profiles.boost_list.empty",
            Self::Followers => "profiles.follow_list.empty_followers",
            Self::Following => "profiles.follow_list.empty_following",
            Self::Likes => "profiles.like_list.empty",
        }
    }

    /// 본인에게만 탭이 보이고, 남이면 API가 403을 준다.
    pub fn is_own_only(self) -> bool {
        match self {
            Self::Posts | Self::Comments | Self::Blog | Self::Boosts => false,
            Self::Followers | Self::Following | Self::Likes => true,
        }
    }

    /// 연합이 꺼지면 글·부스트·팔로워·팔로잉 탭을, 블로그가 꺼지면 블로그 탭을 끈다.
    pub fn is_enabled(self, features: Features) -> bool {
        match self {
            Self::Posts | Self::Boosts | Self::Followers | Self::Following => features.federation,
            Self::Blog => features.blog,
            Self::Comments | Self::Likes => true,
        }
    }

    /// `/@:username`(탭 없음)이 여는 탭. 연합이 꺼지면 글 탭 대신 댓글 탭이다.
    pub fn default_for(features: Features) -> Self {
        if features.federation {
            Self::Posts
        } else {
            Self::Comments
        }
    }

    /// 팔로워·팔로잉 탭이면 목록 방향. 나머지 탭은 `ActivityPage` 목록이다.
    pub fn follow_direction(self) -> Option<FollowDirection> {
        match self {
            Self::Followers => Some(FollowDirection::Followers),
            Self::Following => Some(FollowDirection::Following),
            Self::Posts | Self::Comments | Self::Blog | Self::Boosts | Self::Likes => None,
        }
    }
}

/// 팔로우 목록 방향. 팔로워는 나를 팔로우하는 쪽, 팔로잉은 내가 팔로우하는 쪽이다.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FollowDirection {
    Followers,
    Following,
}

/// 팔로우 행의 상대 계정. 로컬이면 `@username`과 프로필 경로, 원격이면 `@username@server`이고 경로가 없다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct FollowActor {
    pub name: String,
    pub handle: String,
    pub avatar_url: Option<String>,
    pub profile_path: Option<String>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum FollowStatus {
    Pending,
    Accepted,
}

/// 팔로우 한 줄. `id`는 following uuid다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct FollowItem {
    pub id: String,
    pub status: FollowStatus,
    pub actor: FollowActor,
}

/// `GET /users/:username/{followers|following}`. 페이지 없이 전체를 낸다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct FollowPage {
    pub items: Vec<FollowItem>,
}

/// `POST /posts` 201 응답.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct CreatedPost {
    pub post: Post,
}

/// `POST /blog_drafts` 응답. 이 키로 SPA 블로그 편집기(`/blog_posts/new?draft_key=`)를 연다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct BlogDraft {
    pub draft_key: String,
}

/// `GET /blog_drafts/:key` 응답. 꺼내며 지워지는 작성창 본문이다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct BlogDraftBody {
    pub body: String,
}

/// `GET /blog_posts/:slug` 응답(편집기 조회). `status`는 `draft`·`published`다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct BlogPostEditor {
    pub id: String,
    pub title: String,
    pub body: String,
    pub tag_list: Vec<String>,
    pub status: String,
    pub permalink: String,
}

/// `POST /blog_posts`(201, `permalink` 없음)와 `PATCH /blog_posts/:slug` 응답.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct BlogPostSaved {
    pub id: String,
    pub saved_at: String,
    #[serde(default)]
    pub permalink: Option<String>,
}

/// `PATCH /blog_posts/:slug/publish` 응답. 첫 발행에서 slug가 바뀔 수 있어 주소를 돌려준다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct BlogPostPublished {
    pub id: String,
    pub permalink: String,
}

/// `GET /feed?page=N` 응답. `next_page`가 없으면 마지막 페이지다.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct FeedPage {
    pub posts: Vec<Post>,
    pub pagination: FeedPagination,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct FeedPagination {
    pub next_page: Option<u32>,
    pub limit: u32,
}

/// `PUT /followings/:id/accept` 응답.
#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct FollowingResponse {
    pub following: FollowItem,
}

#[cfg(test)]
mod tests {
    use super::*;

    const ALL_ON: Features = Features {
        federation: true,
        blog: true,
    };

    #[test]
    fn profile_tabs_follow_features() {
        assert!(ProfileTab::ALL.iter().all(|tab| tab.is_enabled(ALL_ON)));
        let no_federation = Features {
            federation: false,
            ..ALL_ON
        };
        assert!(!ProfileTab::Posts.is_enabled(no_federation));
        assert!(!ProfileTab::Boosts.is_enabled(no_federation));
        assert!(!ProfileTab::Followers.is_enabled(no_federation));
        assert!(!ProfileTab::Following.is_enabled(no_federation));
        assert!(ProfileTab::Likes.is_enabled(no_federation));
        assert!(ProfileTab::Blog.is_enabled(no_federation));
        let no_blog = Features {
            blog: false,
            ..ALL_ON
        };
        assert!(!ProfileTab::Blog.is_enabled(no_blog));
        assert!(ProfileTab::Posts.is_enabled(no_blog));
        assert!(ProfileTab::Comments.is_enabled(Features {
            federation: false,
            blog: false
        }));
    }

    #[test]
    fn default_profile_tab_skips_disabled_federation() {
        assert_eq!(ProfileTab::default_for(ALL_ON), ProfileTab::Posts);
        let no_federation = Features {
            federation: false,
            ..ALL_ON
        };
        assert_eq!(ProfileTab::default_for(no_federation), ProfileTab::Comments);
        for federation in [true, false] {
            for blog in [true, false] {
                let features = Features { federation, blog };
                assert!(
                    ProfileTab::default_for(features).is_enabled(features),
                    "default tab must be enabled for {features:?}"
                );
            }
        }
    }

    #[test]
    fn blog_posts_contract_deserializes() {
        let list: BlogPostList =
            serde_json::from_str(include_str!("../contract/blog_posts.json")).unwrap();
        assert_eq!(list.drafts[0].id, "lf-draft");
        assert_eq!(list.drafts[0].title, "");
        assert_eq!(list.drafts[0].permalink, None);
        assert_eq!(
            list.published[0].permalink.as_deref(),
            Some("/@john/blog/lf-published")
        );
        assert_eq!(list.trash[0].title, "지운 글");
    }

    #[test]
    fn blog_post_editor_contract_deserializes() {
        let editor: BlogPostEditor =
            serde_json::from_str(include_str!("../contract/blog_post_editor.json")).unwrap();
        assert_eq!(editor.id, "lf-draft");
        assert_eq!(editor.status, "draft");
        assert_eq!(editor.body, "<p>초안</p>");
        assert!(editor.tag_list.is_empty());
        assert_eq!(editor.permalink, "/@john/blog/lf-draft");
    }

    #[test]
    fn blog_save_responses_deserialize() {
        let created: BlogPostSaved =
            serde_json::from_str(r#"{"id":"d1","saved_at":"12:00"}"#).unwrap();
        assert_eq!(created.permalink, None);
        let updated: BlogPostSaved =
            serde_json::from_str(r#"{"id":"d1","saved_at":"12:00","permalink":"/@a/blog/d1"}"#)
                .unwrap();
        assert_eq!(updated.permalink.as_deref(), Some("/@a/blog/d1"));
        let draft: BlogDraftBody = serde_json::from_str(r#"{"body":"<p>x</p>"}"#).unwrap();
        assert_eq!(draft.body, "<p>x</p>");
    }

    #[test]
    fn tab_segments_round_trip() {
        for tab in ProfileTab::ALL {
            assert_eq!(ProfileTab::from_segment(tab.as_segment()), Some(tab));
        }
        let segments: Vec<_> = ProfileTab::ALL.map(ProfileTab::as_segment).into();
        assert_eq!(
            segments,
            [
                "posts",
                "comments",
                "blog",
                "boosts",
                "followers",
                "following",
                "likes"
            ]
        );
        for segment in ["unknown", ""] {
            assert_eq!(ProfileTab::from_segment(segment), None, "{segment}");
        }
    }

    #[test]
    fn only_likes_and_follow_tabs_are_own_only() {
        let own: Vec<_> = ProfileTab::ALL
            .into_iter()
            .filter(|tab| tab.is_own_only())
            .collect();
        assert_eq!(
            own,
            [
                ProfileTab::Followers,
                ProfileTab::Following,
                ProfileTab::Likes
            ]
        );
        assert_eq!(
            ProfileTab::Followers.follow_direction(),
            Some(FollowDirection::Followers)
        );
        assert_eq!(
            ProfileTab::Following.follow_direction(),
            Some(FollowDirection::Following)
        );
        assert_eq!(ProfileTab::Likes.follow_direction(), None);
    }

    #[test]
    fn tab_keys_match_rails_locale_keys() {
        assert_eq!(
            ProfileTab::Posts.label_key(),
            "profiles.activity_tabs.posts"
        );
        assert_eq!(ProfileTab::Posts.empty_key(), "profiles.post_list.empty");
        assert_eq!(
            ProfileTab::Comments.empty_key(),
            "profiles.comment_list.empty"
        );
        assert_eq!(ProfileTab::Blog.empty_key(), "profiles.blog_list.empty");
        assert_eq!(ProfileTab::Boosts.empty_key(), "profiles.boost_list.empty");
        assert_eq!(
            ProfileTab::Likes.label_key(),
            "profiles.activity_tabs.likes"
        );
        assert_eq!(ProfileTab::Likes.empty_key(), "profiles.like_list.empty");
        assert_eq!(
            ProfileTab::Followers.empty_key(),
            "profiles.follow_list.empty_followers"
        );
        assert_eq!(
            ProfileTab::Following.empty_key(),
            "profiles.follow_list.empty_following"
        );
    }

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

    fn featured(card: Option<&str>, hero: Option<&str>) -> FeaturedArticle {
        let mut json: serde_json::Value = serde_json::from_str(
            r#"{"slug":"a","title":null,"display_title":"A","author_name":null,"author_url":null,
            "url":null,"host":null,"likers_count":0,"posts_count":0,"boosts_count":0,
            "published_at":null,"created_at":"2026-01-01T00:00:00+09:00","summary_key":null,
            "tags":[],"liked":false,"boosted":false}"#,
        )
        .unwrap();
        json["thumbnail_card_url"] = card.into();
        json["thumbnail_url"] = hero.into();
        serde_json::from_value(json).unwrap()
    }

    #[test]
    fn hero_srcset_joins_card_and_hero() {
        assert_eq!(
            featured(Some("/c.png"), Some("/h.png")).hero_srcset(),
            Some("/c.png 600w, /h.png 1200w".to_string())
        );
        assert_eq!(featured(Some("/c.png"), None).hero_srcset(), None);
        assert_eq!(featured(None, Some("/h.png")).hero_srcset(), None);
    }
}
