//! 배포별 런타임 설정. 셸과 같은 출처의 `/spa-assets/config.json`에서 읽는다.

use std::collections::HashMap;

use serde::Deserialize;

use crate::i18n::Locale;

pub const CONFIG_PATH: &str = "/spa-assets/config.json";
pub const DEFAULT_GOOGLE_CSE_ID: &str = "119e8b7b7b2f64488";
const DEFAULT_GNAME_PREFIX: &str = "ruby-news-programming-search";

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct Config {
    pub service_name: String,
    pub logo_url: Option<String>,
    pub login_url: String,
    pub api_base: String,
    /// 서비스 브랜드 토큰 override 스타일시트. 없으면 기본 토큰만 쓴다.
    #[serde(default)]
    pub tokens_css: Option<String>,
    /// 서비스 이름 옆 부제(로케일 코드 → 문구). 서비스마다 달라 UI 문구가 아니라 설정에 둔다.
    #[serde(default)]
    pub service_subtitle: HashMap<String, String>,
    /// 홈 화면의 스크린리더 제목(`h1.sr-only`, 로케일 코드 → 문구). 생략하면 기본 로케일 문구를 쓴다.
    #[serde(default)]
    pub home_heading: Localized,
    /// 검색 탭과 Google Programmable Search 설정. 생략하면 기존 Ruby-News 기본값을 쓴다.
    #[serde(default)]
    pub search: SearchConfig,
    /// 정적 문서(`/about`, `/privacy-policy`, `/terms`)의 서비스별 문구·연락처.
    #[serde(default)]
    pub docs: DocsConfig,
    /// 푸터 링크·저작권 연도. 없으면 저작권 줄과 테마 토글만 그린다.
    #[serde(default)]
    pub footer: FooterConfig,
    /// 서비스마다 켜고 끄는 기능. 키가 없으면 켜진다.
    #[serde(default)]
    pub features: Features,
}

/// 검색 설정. `google_cse_id`를 `null` 또는 빈 문자열로 두면 Google 검색 탭을 숨긴다.
#[derive(Clone, Debug, PartialEq, Eq, Deserialize)]
#[serde(default)]
pub struct SearchConfig {
    pub google_cse_id: Option<String>,
    pub gname_prefix: Option<String>,
}

impl Default for SearchConfig {
    fn default() -> Self {
        Self {
            google_cse_id: Some(DEFAULT_GOOGLE_CSE_ID.to_string()),
            gname_prefix: None,
        }
    }
}

impl SearchConfig {
    /// 활성화된 Google CSE ID. `None`이거나 공백뿐이면 Google 검색 탭을 비활성화한다.
    pub fn google_cse_id(&self) -> Option<&str> {
        self.google_cse_id
            .as_deref()
            .map(str::trim)
            .filter(|id| !id.is_empty())
    }

    /// Google CSE element `gname` 접두사. 생략하면 `service_name`을 슬러그로 바꿔 붙인다.
    pub fn gname_prefix(&self, service_name: &str) -> String {
        if let Some(prefix) = self
            .gname_prefix
            .as_deref()
            .map(str::trim)
            .filter(|value| !value.is_empty())
        {
            return prefix.to_string();
        }
        let slug = slugify(service_name);
        if slug.is_empty() {
            DEFAULT_GNAME_PREFIX.to_string()
        } else {
            format!("{slug}-programming-search")
        }
    }
}

fn slugify(value: &str) -> String {
    let mut out = String::new();
    let mut prev_dash = false;
    for ch in value.chars() {
        if ch.is_ascii_alphanumeric() {
            out.push(ch.to_ascii_lowercase());
            prev_dash = false;
        } else if !out.is_empty() && !prev_dash {
            out.push('-');
            prev_dash = true;
        }
    }
    out.trim_end_matches('-').to_string()
}

/// 정적 문서(`/about`, `/privacy-policy`, `/terms`)의 서비스별 문구·연락처.
#[derive(Clone, Debug, Default, PartialEq, Eq, Deserialize)]
#[serde(default)]
pub struct DocsConfig {
    /// `docs.*` 로케일 키별 덮어쓰기 문구. 값 안의 `%{service_name}`은 `Config::service_name`으로 치환한다.
    pub overrides: HashMap<String, String>,
    /// 정적 문서 연락처 링크. 생략(`None`)하면 기본 연락처를, 빈 배열이면 연락처 섹션을 숨긴다.
    pub contacts: Option<Vec<ContactLink>>,
}

#[derive(Clone, Debug, PartialEq, Eq, Deserialize)]
pub struct ContactLink {
    pub prefix: String,
    pub label: String,
    pub href: String,
    #[serde(default)]
    pub rel_me: bool,
}

/// 켜고 끄는 기능. 둘은 독립이며 꺼진 기능의 화면·진입점은 비활성화한다(세부 동작은 `web/README.md` 참고).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(default)]
pub struct Features {
    /// 연합 기능: 피드·짧은 글 상세, 팔로우, 부스트, 원격 작성자 링크.
    pub federation: bool,
    /// 블로그 상세·편집기·관리 기능.
    pub blog: bool,
}

impl Default for Features {
    fn default() -> Self {
        Self {
            federation: true,
            blog: true,
        }
    }
}

/// 로케일 코드 → 문구.
pub type Localized = HashMap<String, String>;

#[derive(Clone, Debug, Default, PartialEq, Deserialize)]
pub struct FooterConfig {
    /// 새 탭으로 여는 외부·서비스 링크(소셜, RSS 등).
    #[serde(default)]
    pub social_links: Vec<FooterLink>,
    /// 같은 탭으로 여는 약관류 서버 화면.
    #[serde(default)]
    pub legal_links: Vec<FooterLink>,
    #[serde(default)]
    pub copyright_year: Option<u16>,
}

#[derive(Clone, Debug, PartialEq, Deserialize)]
pub struct FooterLink {
    pub href: String,
    pub label: Localized,
    /// `LinkIcon`이 RSS 또는 브랜드 아이콘(mastodon, x, github, slack, discord)을 고른다.
    #[serde(default)]
    pub icon: Option<String>,
    /// Mastodon 프로필 인증용 `rel="me"`.
    #[serde(default)]
    pub rel_me: bool,
}

impl FooterLink {
    /// 해당 로케일 문구, 없으면 아무 로케일 문구라도 쓴다.
    pub fn label(&self, locale: Locale) -> &str {
        self.label
            .get(locale.code())
            .or_else(|| self.label.values().next())
            .map(String::as_str)
            .unwrap_or_default()
    }
}

impl Config {
    pub fn subtitle(&self, locale: Locale) -> Option<&str> {
        self.service_subtitle.get(locale.code()).map(String::as_str)
    }

    pub fn home_heading(&self, locale: Locale) -> Option<&str> {
        self.home_heading
            .get(locale.code())
            .map(String::as_str)
            .filter(|text| !text.trim().is_empty())
    }

    pub fn parse(json: &str) -> Result<Self, String> {
        serde_json::from_str(json).map_err(|e| format!("config.json: {e}"))
    }

    /// 셸 head의 `meta[name=spa-config]`(Rails가 싣는다). 없으면 `None`이라 `load`로 받는다(#1279).
    pub fn inline() -> Option<Result<Self, String>> {
        let content = web_sys::window()?
            .document()?
            .query_selector(r#"meta[name="spa-config"]"#)
            .ok()
            .flatten()?
            .get_attribute("content")?;
        Some(Self::parse(&content))
    }

    pub async fn load() -> Result<Self, String> {
        crate::api::get("", CONFIG_PATH)
            .await
            .map_err(|error| format!("{error:?}"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_config_with_optional_fields() {
        let config = Config::parse(
            r#"{"service_name":"Ruby-News","logo_url":null,"login_url":"/login","api_base":"/api/v1"}"#,
        )
        .unwrap();
        assert_eq!(config.service_name, "Ruby-News");
        assert_eq!(config.login_url, "/login");
        assert_eq!(config.tokens_css, None);
        assert_eq!(config.subtitle(Locale::Ko), None);
    }

    #[test]
    fn picks_service_subtitle_by_locale() {
        let config = Config::parse(
            r#"{"service_name":"Ruby-News","logo_url":null,"login_url":"/login","api_base":"/api/v1",
                "service_subtitle":{"ko":"루비 AI 뉴스","ja":"Ruby AIニュース"}}"#,
        )
        .unwrap();
        assert_eq!(config.subtitle(Locale::Ko), Some("루비 AI 뉴스"));
        assert_eq!(config.subtitle(Locale::Ja), Some("Ruby AIニュース"));
    }

    #[test]
    fn parses_footer_links_and_falls_back_to_any_label() {
        let config = Config::parse(
            r#"{"service_name":"Ruby-News","logo_url":null,"login_url":"/login","api_base":"/api/v1",
                "footer":{"copyright_year":2025,
                  "social_links":[{"href":"https://ruby.social/@news_kr","icon":"mastodon","rel_me":true,"label":{"ko":"Mastodon"}}],
                  "legal_links":[{"href":"/terms","label":{"ko":"이용약관","ja":"利用規約"}}]}}"#,
        )
        .unwrap();
        let footer = &config.footer;
        assert_eq!(footer.copyright_year, Some(2025));
        assert!(footer.social_links[0].rel_me);
        assert_eq!(footer.social_links[0].label(Locale::Ja), "Mastodon");
        assert_eq!(footer.legal_links[0].label(Locale::Ja), "利用規約");
        assert_eq!(footer.legal_links[0].icon, None);
    }

    #[test]
    fn footer_is_optional() {
        let config = Config::parse(
            r#"{"service_name":"x","logo_url":null,"login_url":"/login","api_base":"/api/v1"}"#,
        )
        .unwrap();
        assert_eq!(config.footer, FooterConfig::default());
    }

    #[test]
    fn features_default_to_enabled() {
        let config = Config::parse(
            r#"{"service_name":"x","logo_url":null,"login_url":"/login","api_base":"/api/v1"}"#,
        )
        .unwrap();
        assert_eq!(
            config.features,
            Features {
                federation: true,
                blog: true
            }
        );
    }

    #[test]
    fn features_turn_off_one_by_one() {
        let config = Config::parse(
            r#"{"service_name":"x","logo_url":null,"login_url":"/login","api_base":"/api/v1",
                "features":{"federation":false}}"#,
        )
        .unwrap();
        assert!(!config.features.federation);
        assert!(config.features.blog);
    }

    #[test]
    fn rejects_invalid_feature_value_types() {
        for bad in [
            r#"{"service_name":"x","logo_url":null,"login_url":"/login","api_base":"/api/v1","features":{"federation":null}}"#,
            r#"{"service_name":"x","logo_url":null,"login_url":"/login","api_base":"/api/v1","features":{"blog":"false"}}"#,
        ] {
            assert!(Config::parse(bad).is_err(), "{bad}");
        }
    }

    #[test]
    fn rejects_config_without_required_fields() {
        assert!(Config::parse(r#"{"service_name":"x"}"#).is_err());
    }

    #[test]
    fn search_defaults_and_can_disable_google_cse() {
        let default_cfg = Config::parse(
            r#"{"service_name":"Ruby-News","logo_url":null,"login_url":"/login","api_base":"/api/v1"}"#,
        )
        .unwrap();
        assert_eq!(
            default_cfg.search.google_cse_id(),
            Some(DEFAULT_GOOGLE_CSE_ID)
        );
        assert_eq!(
            default_cfg.search.gname_prefix(&default_cfg.service_name),
            "ruby-news-programming-search"
        );

        let swift_cfg = Config::parse(
            r#"{"service_name":"Swift-News","logo_url":null,"login_url":"/login","api_base":"/api/v1",
                "search":{"google_cse_id":null}}"#,
        )
        .unwrap();
        assert_eq!(swift_cfg.search.google_cse_id(), None);
        assert_eq!(
            swift_cfg.search.gname_prefix(&swift_cfg.service_name),
            "swift-news-programming-search"
        );

        let custom_cfg = Config::parse(
            r#"{"service_name":"Swift-News","logo_url":null,"login_url":"/login","api_base":"/api/v1",
                "search":{"google_cse_id":"custom-cx","gname_prefix":"swift-custom"}}"#,
        )
        .unwrap();
        assert_eq!(custom_cfg.search.google_cse_id(), Some("custom-cx"));
        assert_eq!(
            custom_cfg.search.gname_prefix(&custom_cfg.service_name),
            "swift-custom"
        );
    }

    #[test]
    fn parses_home_heading_and_docs_overrides() {
        let config = Config::parse(
            r#"{"service_name":"Swift-News","logo_url":null,"login_url":"/login","api_base":"/api/v1",
                "home_heading":{"ko":"Swift 개발자를 위한 AI 뉴스","ja":"Swift開発者のためのAIニュース"},
                "docs":{
                    "overrides":{"docs.about.lead":"Swift 생태계 뉴스입니다."},
                    "contacts":[{"prefix":"GitHub: ","label":"stadia/swift-news","href":"https://github.com/stadia/swift-news"}]
                }}"#,
        )
        .unwrap();
        assert_eq!(
            config.home_heading(Locale::Ko),
            Some("Swift 개발자를 위한 AI 뉴스")
        );
        assert_eq!(
            config.home_heading(Locale::Ja),
            Some("Swift開発者のためのAIニュース")
        );
        assert_eq!(
            config
                .docs
                .overrides
                .get("docs.about.lead")
                .map(String::as_str),
            Some("Swift 생태계 뉴스입니다.")
        );
        let contacts = config.docs.contacts.as_ref().unwrap();
        assert_eq!(contacts.len(), 1);
        assert_eq!(contacts[0].label, "stadia/swift-news");
        assert!(!contacts[0].rel_me);
    }
}
