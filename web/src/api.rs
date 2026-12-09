//! 같은 출처 `/api/v1` 호출. 인증은 브라우저가 보내는 HttpOnly 세션 쿠키가 맡는다.

use gloo_net::http::{Request, RequestBuilder};
use leptos::prelude::{Set, document, use_context};
use serde::Serialize;
use serde::de::DeserializeOwned;

use crate::app::ServerNavigate;
use crate::types::{
    ErrorBody, FieldErrors, FollowDirection, FormRedirect, LoginResponse, PostErrors, ProfileTab,
};

#[derive(Clone, Debug, PartialEq)]
pub enum ApiError {
    Unauthorized,
    NotFound,
    Status(u16, Option<String>),
    /// 422 `validation_failed`. 문구는 서버 로케일로 만들어진다.
    Invalid {
        messages: Vec<String>,
        url_messages: Vec<String>,
    },
    /// 429 중 본문에 안내 문구(`message`)가 있는 응답.
    RateLimited(String),
    Network(String),
    Decode(String),
}

impl ApiError {
    /// 실패 응답을 해석한다. 계약의 `{ "error": "<code>" }`에 더해 422 `validation_failed`의
    /// `messages`·`url_messages`와 429의 `message`를 읽는다.
    pub fn from_response(status: u16, body: &str) -> Self {
        match status {
            401 => Self::Unauthorized,
            404 => Self::NotFound,
            // 블로그 편집 API의 검증 실패는 `{ "errors": [...] }`다.
            422 if let Ok(PostErrors { errors }) = serde_json::from_str(body) => Self::Invalid {
                messages: errors,
                url_messages: vec![],
            },
            _ => match serde_json::from_str::<ErrorBody>(body).ok() {
                Some(b) if status == 422 && b.error == "validation_failed" => Self::Invalid {
                    messages: b.messages,
                    url_messages: b.url_messages,
                },
                Some(ErrorBody {
                    message: Some(message),
                    ..
                }) if status == 429 => Self::RateLimited(message),
                b => Self::Status(status, b.map(|b| b.error)),
            },
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Method {
    Post,
    Put,
    Patch,
    Delete,
}

pub fn api_url(api_base: &str, path: &str) -> String {
    format!("{}{}", api_base.trim_end_matches('/'), path)
}

/// URL 경로 세그먼트와 쿼리 값으로 쓰도록 비예약 문자(RFC 3986) 외를 퍼센트 인코딩한다.
pub fn encode_component(value: &str) -> String {
    value
        .bytes()
        .map(|b| match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                (b as char).to_string()
            }
            _ => format!("%{b:02X}"),
        })
        .collect()
}

/// 기사 경로. `suffix`가 빈 문자열이면 SPA 화면 링크(`/articles/:slug`), `/posts`·`/markdown` 등이면 `api_base` 뒤에 붙는 API 하위 경로다.
pub fn article_path(slug: &str, suffix: &str) -> String {
    format!("/articles/{}{suffix}", encode_component(slug))
}

/// 글 경로. 화면 링크(`/posts/:slug`)와 API 하위 경로(`/like` 등)를 같은 규칙으로 만든다.
pub fn post_path(slug: &str, suffix: &str) -> String {
    format!("/posts/{}{suffix}", encode_component(slug))
}

/// 블로그 스레드 API 경로(`api_base` 뒤에 붙는다).
pub fn blog_thread_path(username: &str, slug: &str) -> String {
    format!(
        "/users/{}/blog/{}",
        encode_component(username),
        encode_component(slug)
    )
}

/// 프로필 카드 API 경로.
pub fn profile_path(username: &str) -> String {
    format!("/users/{}", encode_component(username))
}

/// 프로필 공개 탭 목록 API 경로.
pub fn profile_tab_path(username: &str, tab: ProfileTab, page: u32) -> String {
    format!(
        "{}/{}?page={page}",
        profile_path(username),
        tab.as_segment()
    )
}

/// 팔로워·팔로잉 목록 API 경로.
pub fn follow_list_path(username: &str, direction: FollowDirection) -> String {
    let segment = match direction {
        FollowDirection::Followers => "followers",
        FollowDirection::Following => "following",
    };
    format!("{}/{segment}", profile_path(username))
}

/// 팔로우 요청 수락 API 경로.
pub fn accept_following_path(id: &str) -> String {
    format!("{}/accept", following_path(id))
}

/// 팔로우 거절·언팔로우(DELETE) API 경로.
pub fn following_path(id: &str) -> String {
    format!("/followings/{}", encode_component(id))
}

/// 피드 API 경로.
pub fn feed_path(page: u32) -> String {
    format!("/feed?page={page}")
}

/// 본인 블로그 관리 목록 API 경로.
pub const BLOG_POSTS_PATH: &str = "/blog_posts";

/// 블로그 관리 동작 API 경로. `suffix`는 `""`(삭제), `"/undiscard"`(복구), `"/permanent"`(완전 삭제).
pub fn blog_post_path(slug: &str, suffix: &str) -> String {
    format!("{BLOG_POSTS_PATH}/{}{suffix}", encode_component(slug))
}

/// 블로그 편집기로 넘길 작성창 본문 보관 API 경로.
pub const BLOG_DRAFTS_PATH: &str = "/blog_drafts";

/// 보관한 작성창 본문을 꺼내는 API 경로(한 번 꺼내면 지워진다).
pub fn blog_draft_path(key: &str) -> String {
    format!("{BLOG_DRAFTS_PATH}/{}", encode_component(key))
}

/// 로그인 후 돌아올 위치(경로·쿼리·프래그먼트)를 `return_to` 하나로 담는다.
pub fn login_redirect_url(login_url: &str, return_to: &str) -> String {
    let separator = if login_url.contains('?') { '&' } else { '?' };
    format!(
        "{login_url}{separator}return_to={}",
        encode_component(return_to)
    )
}

/// 401을 받은 뒤 로그인 화면으로 전체 페이지를 이동한다. `ServerNavigate` 문맥(테스트)이 있으면 그쪽에 기록한다.
pub fn redirect_to_login(login_url: &str) {
    let window = web_sys::window().expect("window");
    let location = window.location();
    let return_to = format!(
        "{}{}{}",
        location.pathname().unwrap_or_default(),
        location.search().unwrap_or_default(),
        location.hash().unwrap_or_default()
    );
    assign_location(&login_redirect_url(login_url, &return_to), use_context());
}

/// 서버 화면으로 전체 페이지를 이동한다. `server`(테스트의 `ServerNavigate` 문맥)가 있으면 그쪽에 기록한다.
/// 이벤트 핸들러에서는 문맥을 찾을 수 없으므로 호출부가 컴포넌트를 만들 때 받아 둔 값을 넘긴다.
pub fn assign_location(url: &str, server: Option<ServerNavigate>) {
    match server {
        Some(ServerNavigate(target)) => target.set(Some(url.to_string())),
        None => {
            if let Err(error) = web_sys::window().expect("window").location().assign(url) {
                leptos::logging::error!("location.assign({url}) failed: {error:?}");
            }
        }
    }
}

pub async fn get<T: DeserializeOwned>(api_base: &str, path: &str) -> Result<T, ApiError> {
    send_request(
        Request::get(&api_url(api_base, path)),
        path,
        None,
        DEFAULT_TIMEOUT_MS,
    )
    .await
}

/// 쿠키 쓰기는 기존 API가 지원하는 JSON 요청으로 보낸다.
pub async fn send<T: DeserializeOwned>(
    method: Method,
    api_base: &str,
    path: &str,
) -> Result<T, ApiError> {
    send_request(
        method_builder(method, &api_url(api_base, path)).header("Content-Type", "application/json"),
        path,
        None,
        DEFAULT_TIMEOUT_MS,
    )
    .await
}

/// 쿠키 세션을 끝낸다(`DELETE /auth/logout`, 204). JSON 요청이라 CSRF 면제를 받는다.
pub async fn logout(api_base: &str) -> Result<(), ApiError> {
    send::<()>(Method::Delete, api_base, "/auth/logout").await
}

/// 로그인 실패. 화면이 사유별 문구를 고른다.
#[derive(Clone, Debug, PartialEq)]
pub enum LoginError {
    /// 401. 서버가 준 사유(`unconfirmed` 등), 없으면 `invalid`.
    Rejected(String),
    /// 429의 안내 문구.
    RateLimited(String),
    Failed(ApiError),
}

impl LoginError {
    pub fn from_response(status: u16, body: &str) -> Self {
        let error = serde_json::from_str::<ErrorBody>(body).ok();
        match (status, error) {
            (401, error) => Self::Rejected(
                error
                    .and_then(|e| e.reason)
                    .unwrap_or_else(|| "invalid".to_string()),
            ),
            (
                429,
                Some(ErrorBody {
                    message: Some(message),
                    ..
                }),
            ) => Self::RateLimited(message),
            _ => Self::Failed(ApiError::from_response(status, body)),
        }
    }
}

/// 쿠키 세션으로 로그인한다. 공용 `send_request`는 401 본문(사유)을 버리므로 여기서 직접 보낸다.
pub async fn login(
    api_base: &str,
    email: &str,
    password: &str,
) -> Result<LoginResponse, LoginError> {
    let body = serde_json::json!({
        "user": { "email": email, "password": password },
        "session_only": true,
    })
    .to_string();
    let failed = |error: ApiError| {
        leptos::logging::error!("API /auth/login: {error:?}");
        LoginError::Failed(error)
    };
    let response = with_timeout(Request::post(&api_url(api_base, "/auth/login")))
        .header("Content-Type", "application/json")
        .header("Accept", "application/json")
        .body(body)
        .map_err(|e| failed(ApiError::Network(e.to_string())))?
        .send()
        .await
        .map_err(|e| failed(ApiError::Network(e.to_string())))?;
    let status = response.status();
    if !response.ok() {
        let body = response.text().await.unwrap_or_default();
        return Err(match LoginError::from_response(status, &body) {
            LoginError::Failed(error) => failed(error),
            error => error,
        });
    }
    response
        .json()
        .await
        .map_err(|e| failed(ApiError::Decode(e.to_string())))
}

/// 계정 폼(가입·비밀번호 재설정·확인 메일·계정 편집·비밀번호 변경) 제출 실패.
#[derive(Clone, Debug, PartialEq)]
pub enum FormError {
    /// 422 `validation_failed`. `fields`는 속성별 문구(없으면 빈 map).
    Invalid {
        messages: Vec<String>,
        fields: FieldErrors,
    },
    /// 429의 안내 문구.
    RateLimited(String),
    Failed(ApiError),
}

impl FormError {
    pub fn from_response(status: u16, body: &str) -> Self {
        match (status, serde_json::from_str::<ErrorBody>(body).ok()) {
            (422, Some(b)) if b.error == "validation_failed" => Self::Invalid {
                messages: b.messages,
                fields: b.fields,
            },
            (
                429,
                Some(ErrorBody {
                    message: Some(message),
                    ..
                }),
            ) => Self::RateLimited(message),
            _ => Self::Failed(ApiError::from_response(status, body)),
        }
    }
}

fn form_failed(path: &str, error: ApiError) -> FormError {
    leptos::logging::error!("API {path}: {error:?}");
    FormError::Failed(error)
}

/// 계정 폼 응답을 읽는다. 401 등 실패 본문을 `FormError`로 읽으려고 공용 `send_request`를 쓰지 않는다.
async fn read_form_response(
    path: &str,
    sent: Result<gloo_net::http::Response, gloo_net::Error>,
) -> Result<FormRedirect, FormError> {
    let response = sent.map_err(|e| form_failed(path, ApiError::Network(e.to_string())))?;
    let status = response.status();
    if !response.ok() {
        let body = response.text().await.unwrap_or_default();
        return Err(match FormError::from_response(status, &body) {
            FormError::Failed(error) => form_failed(path, error),
            error => error,
        });
    }
    response
        .json()
        .await
        .map_err(|e| form_failed(path, ApiError::Decode(e.to_string())))
}

/// 계정 폼을 JSON으로 보낸다.
pub async fn submit_form(
    api_base: &str,
    method: Method,
    path: &str,
    body: &impl Serialize,
) -> Result<FormRedirect, FormError> {
    let body = serde_json::to_string(body)
        .map_err(|e| form_failed(path, ApiError::Decode(e.to_string())))?;
    let sent = with_timeout(method_builder(method, &api_url(api_base, path)))
        .header("Content-Type", "application/json")
        .header("Accept", "application/json")
        .body(body)
        .map_err(|e| form_failed(path, ApiError::Network(e.to_string())))?
        .send()
        .await;
    read_form_response(path, sent).await
}

/// 셸 head의 `meta[name=<name>]` 값.
pub fn meta_content(name: &str) -> Option<String> {
    document()
        .query_selector(&format!(r#"meta[name="{name}"]"#))
        .ok()
        .flatten()
        .and_then(|meta| meta.get_attribute("content"))
}

/// 셸 head의 CSRF 토큰(`csrf-token` meta). 로그인 전용 셸과 계정 셸에만 있다.
pub fn csrf_token() -> Option<String> {
    meta_content("csrf-token")
}

/// `url`이 셸(현재 페이지)과 같은 출처인가. 상대 경로는 같은 출처이고, 해석하지 못하면 아니다.
fn same_origin(url: &str) -> bool {
    let Some(origin) = web_sys::window().and_then(|w| w.location().origin().ok()) else {
        return false;
    };
    web_sys::Url::new_with_base(url, &origin).is_ok_and(|resolved| resolved.origin() == origin)
}

/// 파일이 든 계정 폼을 multipart로 보낸다. JSON이 아니라 CSRF 면제를 받지 못하므로 `X-CSRF-Token`을 싣는다.
/// Content-Type은 브라우저가 boundary와 함께 정하도록 두고, 업로드라 타임아웃은 길게 준다.
pub async fn submit_multipart(
    api_base: &str,
    method: Method,
    path: &str,
    body: web_sys::FormData,
) -> Result<FormRedirect, FormError> {
    let mut builder = with_timeout_ms(
        method_builder(method, &api_url(api_base, path)),
        UPLOAD_TIMEOUT_MS,
    )
    .header("Accept", "application/json");
    // 토큰은 셸과 같은 출처로만 보낸다(`api_base`가 다른 호스트일 수 있다).
    if let Some(token) = csrf_token().filter(|_| same_origin(&api_url(api_base, path))) {
        builder = builder.header("X-CSRF-Token", &token);
    }
    let sent = builder
        .body(body)
        .map_err(|e| form_failed(path, ApiError::Network(e.to_string())))?
        .send()
        .await;
    read_form_response(path, sent).await
}

/// 서버가 준 이동처 중 같은 출처 경로만 쓰고, 그 밖(외부 주소·`//`·역슬래시·제어 문자)은 `/`로 돌린다.
/// 브라우저가 탭·개행을 지우므로 `/\t/evil.example`이 `//evil.example`이 되는 경우까지 막는다.
pub fn local_redirect_target(target: &str) -> &str {
    if target.starts_with('/')
        && !target.starts_with("//")
        && !target.contains('\\')
        && !target.contains(char::is_control)
    {
        target
    } else {
        "/"
    }
}

fn method_builder(method: Method, url: &str) -> RequestBuilder {
    match method {
        Method::Post => Request::post(url),
        Method::Put => Request::put(url),
        Method::Patch => Request::patch(url),
        Method::Delete => Request::delete(url),
    }
}

/// 메서드를 지정해 JSON 본문을 보낸다(블로그 편집기의 생성·저장·발행).
/// 기본 15초 대신 앞단 프록시 상한보다 긴 `EDITOR_WRITE_TIMEOUT_MS`로 기다린다. 클라이언트가 먼저 끊은
/// 요청이 서버에서 늦게 커밋되면 그 뒤 보낸 발행 내용을 덮거나 초안을 하나 더 만들기 때문이다(#1292).
/// 상한을 아예 없애지 않는 것은, 응답 없는 연결에서 편집기가 저장 중에 멈추지 않게 하려는 것이다.
pub async fn send_json_as<T: DeserializeOwned, B: Serialize>(
    method: Method,
    api_base: &str,
    path: &str,
    body: &B,
) -> Result<T, ApiError> {
    let body = serde_json::to_string(body).map_err(|e| ApiError::Decode(e.to_string()))?;
    let builder =
        method_builder(method, &api_url(api_base, path)).header("Content-Type", "application/json");
    send_request(builder, path, Some(body), EDITOR_WRITE_TIMEOUT_MS).await
}

/// JSON 본문을 실어 보낸다(댓글 작성 등).
pub async fn send_json<T: DeserializeOwned, B: Serialize>(
    api_base: &str,
    path: &str,
    body: &B,
) -> Result<T, ApiError> {
    send_json_with_timeout(api_base, path, body, DEFAULT_TIMEOUT_MS).await
}

/// 서버가 요청 안에서 오래 일하는 쓰기(기사 등록의 원문 가져오기 등)는 타임아웃을 따로 준다.
pub async fn send_json_with_timeout<T: DeserializeOwned, B: Serialize>(
    api_base: &str,
    path: &str,
    body: &B,
    timeout_ms: u32,
) -> Result<T, ApiError> {
    let body = serde_json::to_string(body).map_err(|e| ApiError::Decode(e.to_string()))?;
    let builder =
        Request::post(&api_url(api_base, path)).header("Content-Type", "application/json");
    send_request(builder, path, Some(body), timeout_ms).await
}

const DEFAULT_TIMEOUT_MS: u32 = 15_000;
/// Cloudflare가 오리진 응답을 기다리는 상한(약 100초, 넘으면 524)보다 길게 둔다.
/// 이 안에서는 클라이언트보다 프록시가 먼저 끊으므로, 클라이언트 타임아웃은 응답 없는 연결에서만 걸린다.
const EDITOR_WRITE_TIMEOUT_MS: u32 = 180_000;
const UPLOAD_TIMEOUT_MS: u32 = 60_000;

pub fn with_timeout(builder: RequestBuilder) -> RequestBuilder {
    with_timeout_ms(builder, DEFAULT_TIMEOUT_MS)
}

fn with_timeout_ms(builder: RequestBuilder, timeout_ms: u32) -> RequestBuilder {
    builder.abort_signal(Some(&web_sys::AbortSignal::timeout_with_u32(timeout_ms)))
}

async fn send_request<T: DeserializeOwned>(
    builder: RequestBuilder,
    path: &str,
    body: Option<String>,
    timeout_ms: u32,
) -> Result<T, ApiError> {
    let result = fetch_json(builder, body, timeout_ms).await;
    if let Err(error) = &result
        && !matches!(error, ApiError::NotFound | ApiError::Unauthorized)
    {
        let endpoint = path.split('?').next().unwrap_or(path);
        leptos::logging::error!("API {endpoint}: {error:?}");
    }
    result
}

async fn fetch_json<T: DeserializeOwned>(
    builder: RequestBuilder,
    body: Option<String>,
    timeout_ms: u32,
) -> Result<T, ApiError> {
    let builder = with_timeout_ms(builder, timeout_ms).header("Accept", "application/json");
    let sent = match body {
        Some(body) => {
            builder
                .body(body)
                .map_err(|e| ApiError::Network(e.to_string()))?
                .send()
                .await
        }
        None => builder.send().await,
    };
    let response = sent.map_err(|e| ApiError::Network(e.to_string()))?;
    if !response.ok() {
        let status = response.status();
        // 401·404는 본문과 무관하게 분류한다(본문 읽기 실패로 로그인 이동이 빠지지 않게).
        if matches!(status, 401 | 404) {
            return Err(ApiError::from_response(status, ""));
        }
        return Err(match response.text().await {
            Ok(body) => ApiError::from_response(status, &body),
            // 4xx는 이미 확정된 클라이언트 오류이므로 본문 읽기 실패를 Network(불확실)로 덮지 않는다.
            Err(_) if (400..500).contains(&status) => ApiError::Status(status, None),
            Err(error) => ApiError::Network(format!("HTTP {status}: {error}")),
        });
    }
    // 204(거절·언팔로우 등)는 본문이 없으므로 `()`처럼 null을 받는 타입으로 읽는다.
    if response.status() == 204 {
        return serde_json::from_str("null").map_err(|e| ApiError::Decode(e.to_string()));
    }
    response
        .json::<T>()
        .await
        .map_err(|e| ApiError::Decode(e.to_string()))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_login_failures() {
        let rejected = |body: &str| LoginError::from_response(401, body);
        assert_eq!(
            rejected(r#"{"error":"unauthorized","reason":"unconfirmed"}"#),
            LoginError::Rejected("unconfirmed".into())
        );
        // 사유가 없거나 본문을 읽지 못하면 잘못된 자격 증명으로 본다.
        for body in [r#"{"error":"unauthorized"}"#, "", "not json"] {
            assert_eq!(
                rejected(body),
                LoginError::Rejected("invalid".into()),
                "{body}"
            );
        }
        assert_eq!(
            LoginError::from_response(429, r#"{"error":"rate_limited","message":"잠시 후"}"#),
            LoginError::RateLimited("잠시 후".into())
        );
        assert_eq!(
            LoginError::from_response(500, ""),
            LoginError::Failed(ApiError::Status(500, None))
        );
    }

    #[test]
    fn reads_form_failures() {
        let invalid = FormError::from_response(
            422,
            r#"{"error":"validation_failed","messages":["토큰이 잘못됨"],"fields":{"reset_password_token":["잘못됨"]}}"#,
        );
        assert_eq!(
            invalid,
            FormError::Invalid {
                messages: vec!["토큰이 잘못됨".into()],
                fields: FieldErrors::from([("reset_password_token".into(), vec!["잘못됨".into()])]),
            }
        );
        // fields가 없는 기존 모양은 빈 map이다.
        assert_eq!(
            FormError::from_response(422, r#"{"error":"validation_failed","messages":["x"]}"#),
            FormError::Invalid {
                messages: vec!["x".into()],
                fields: FieldErrors::new(),
            }
        );
        assert_eq!(
            FormError::from_response(429, r#"{"error":"rate_limited","message":"잠시 후"}"#),
            FormError::RateLimited("잠시 후".into())
        );
        assert_eq!(
            FormError::from_response(429, r#"{"error":"rate_limited"}"#),
            FormError::Failed(ApiError::Status(429, Some("rate_limited".into())))
        );
        assert_eq!(
            FormError::from_response(500, ""),
            FormError::Failed(ApiError::Status(500, None))
        );
        // 422라도 validation_failed가 아니면 검증 실패로 읽지 않는다.
        assert_eq!(
            FormError::from_response(422, r#"{"error":"unprocessable"}"#),
            FormError::Failed(ApiError::Status(422, Some("unprocessable".into())))
        );
    }

    #[test]
    fn keeps_redirect_targets_on_this_origin() {
        assert_eq!(local_redirect_target("/login"), "/login");
        for target in [
            "https://evil.example",
            "//evil.example",
            "/\\evil",
            "/\t/evil.example",
            "/\n/evil.example",
            "",
        ] {
            assert_eq!(local_redirect_target(target), "/", "{target}");
        }
    }

    #[test]
    fn builds_article_paths() {
        assert_eq!(article_path("ruby-3-4", ""), "/articles/ruby-3-4");
        assert_eq!(
            article_path("ruby-3-4", "/posts"),
            "/articles/ruby-3-4/posts"
        );
        assert_eq!(
            article_path("ruby-3-4", "/markdown"),
            "/articles/ruby-3-4/markdown"
        );
        assert_eq!(
            article_path("루비 3", ""),
            "/articles/%EB%A3%A8%EB%B9%84%203"
        );
    }

    #[test]
    fn builds_post_and_blog_thread_paths() {
        assert_eq!(post_path("a-b", "/like"), "/posts/a-b/like");
        assert_eq!(post_path("12", ""), "/posts/12");
        assert_eq!(
            blog_thread_path("john", "루비"),
            "/users/john/blog/%EB%A3%A8%EB%B9%84"
        );
    }

    #[test]
    fn builds_profile_paths() {
        assert_eq!(profile_path("ruby.kr"), "/users/ruby.kr");
        assert_eq!(profile_path("한"), "/users/%ED%95%9C");
        assert_eq!(
            profile_tab_path("한", ProfileTab::Boosts, 2),
            "/users/%ED%95%9C/boosts?page=2"
        );
    }

    #[test]
    fn builds_blog_post_paths() {
        assert_eq!(blog_post_path("a b", ""), "/blog_posts/a%20b");
        assert_eq!(
            blog_post_path("lf", "/undiscard"),
            "/blog_posts/lf/undiscard"
        );
        assert_eq!(
            blog_post_path("lf", "/permanent"),
            "/blog_posts/lf/permanent"
        );
    }

    #[test]
    fn builds_blog_draft_path() {
        assert_eq!(
            blog_draft_path("8402afdac36ed7b0"),
            "/blog_drafts/8402afdac36ed7b0"
        );
        assert_eq!(blog_draft_path("a/b c"), "/blog_drafts/a%2Fb%20c");
        assert_eq!(blog_post_path("lf", "/publish"), "/blog_posts/lf/publish");
    }

    #[test]
    fn reads_editor_errors_body_as_invalid() {
        assert_eq!(
            ApiError::from_response(422, r#"{"errors":["제목을 입력해 주세요"]}"#),
            ApiError::Invalid {
                messages: vec!["제목을 입력해 주세요".into()],
                url_messages: vec![]
            }
        );
        // 422가 아니거나 모양이 다르면 기존 분류를 따른다.
        assert_eq!(
            ApiError::from_response(500, r#"{"errors":["x"]}"#),
            ApiError::Status(500, None)
        );
    }

    #[test]
    fn builds_feed_path() {
        assert_eq!(feed_path(2), "/feed?page=2");
    }

    #[test]
    fn builds_follow_paths() {
        assert_eq!(
            follow_list_path("한", FollowDirection::Followers),
            "/users/%ED%95%9C/followers"
        );
        assert_eq!(
            follow_list_path("ruby.kr", FollowDirection::Following),
            "/users/ruby.kr/following"
        );
        assert_eq!(
            accept_following_path("7f0c-a/b"),
            "/followings/7f0c-a%2Fb/accept"
        );
        assert_eq!(following_path("7f0c-a/b"), "/followings/7f0c-a%2Fb");
    }

    #[test]
    fn maps_status_codes_to_errors() {
        assert_eq!(ApiError::from_response(401, ""), ApiError::Unauthorized);
        assert_eq!(
            ApiError::from_response(404, r#"{"error":"not_found"}"#),
            ApiError::NotFound
        );
        assert_eq!(
            ApiError::from_response(422, r#"{"error":"invalid"}"#),
            ApiError::Status(422, Some("invalid".into()))
        );
        assert_eq!(
            ApiError::from_response(500, "<html>"),
            ApiError::Status(500, None)
        );
    }

    #[test]
    fn reads_validation_and_rate_limit_messages() {
        assert_eq!(
            ApiError::from_response(
                422,
                r#"{"error":"validation_failed","messages":["a"],"url_messages":["b"]}"#
            ),
            ApiError::Invalid {
                messages: vec!["a".into()],
                url_messages: vec!["b".into()]
            }
        );
        assert_eq!(
            ApiError::from_response(422, r#"{"error":"validation_failed","messages":["a"]}"#),
            ApiError::Invalid {
                messages: vec!["a".into()],
                url_messages: vec![]
            }
        );
        assert_eq!(
            ApiError::from_response(422, r#"{"error":"invalid_parent"}"#),
            ApiError::Status(422, Some("invalid_parent".into()))
        );
        assert_eq!(
            ApiError::from_response(429, r#"{"error":"rate_limited","message":"잠시 후"}"#),
            ApiError::RateLimited("잠시 후".into())
        );
        assert_eq!(
            ApiError::from_response(429, r#"{"error":"Rate limit exceeded"}"#),
            ApiError::Status(429, Some("Rate limit exceeded".into()))
        );
    }

    #[test]
    fn joins_api_base_and_path() {
        assert_eq!(api_url("/api/v1/", "/articles"), "/api/v1/articles");
        assert_eq!(api_url("/api/v1", "/articles"), "/api/v1/articles");
    }

    #[test]
    fn builds_login_url_with_encoded_return_to() {
        assert_eq!(
            login_redirect_url("/login", "/articles/a-b?x=1#c"),
            "/login?return_to=%2Farticles%2Fa-b%3Fx%3D1%23c"
        );
        assert_eq!(
            login_redirect_url("/login?locale=ja", "/tag/루비"),
            "/login?locale=ja&return_to=%2Ftag%2F%EB%A3%A8%EB%B9%84"
        );
    }
}
