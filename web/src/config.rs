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
}

impl Config {
    pub fn subtitle(&self, locale: Locale) -> Option<&str> {
        self.service_subtitle.get(locale.code()).map(String::as_str)
    }

    pub fn parse(json: &str) -> Result<Self, String> {
        serde_json::from_str(json).map_err(|e| format!("config.json: {e}"))
    }

    pub async fn load() -> Result<Self, String> {
        let response = gloo_net::http::Request::get(CONFIG_PATH)
            .send()
            .await
            .map_err(|e| e.to_string())?;
        if !response.ok() {
            return Err(format!("config.json: HTTP {}", response.status()));
        }
        Self::parse(&response.text().await.map_err(|e| e.to_string())?)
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
    fn rejects_config_without_required_fields() {
        assert!(Config::parse(r#"{"service_name":"x"}"#).is_err());
    }
}
