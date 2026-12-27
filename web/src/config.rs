//! 배포별 런타임 설정. 셸과 같은 출처의 `/spa-assets/config.json`에서 읽는다.

use std::collections::HashMap;

use serde::Deserialize;

use crate::i18n::Locale;

pub const CONFIG_PATH: &str = "/spa-assets/config.json";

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
    /// 푸터 링크·저작권 연도. 없으면 저작권 줄과 테마 토글만 그린다.
    #[serde(default)]
    pub footer: FooterConfig,
    /// 서비스마다 켜고 끄는 기능. 키가 없으면 켜진다.
    #[serde(default)]
    pub features: Features,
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
}
