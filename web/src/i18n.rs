//! UI 문구와 날짜 포맷. 로케일은 셸이 정한 `<html lang>`을 따른다(백엔드가 콘텐츠 로케일을 정한다).

use std::collections::HashMap;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Locale {
    Ko,
    Ja,
}

impl Locale {
    pub fn from_lang(lang: &str) -> Self {
        if lang.to_ascii_lowercase().starts_with("ja") {
            Self::Ja
        } else {
            Self::Ko
        }
    }

    pub fn from_document() -> Self {
        let lang = web_sys::window()
            .and_then(|w| w.document())
            .and_then(|d| d.document_element())
            .and_then(|e| e.get_attribute("lang"))
            .unwrap_or_default();
        Self::from_lang(&lang)
    }

    /// `<html lang>`·설정 키에 쓰는 코드.
    pub fn code(self) -> &'static str {
        match self {
            Self::Ko => "ko",
            Self::Ja => "ja",
        }
    }
}

#[derive(Clone, Debug)]
pub struct I18n {
    locale: Locale,
    messages: HashMap<String, String>,
}

impl I18n {
    pub fn new(locale: Locale) -> Self {
        let source = match locale {
            Locale::Ko => include_str!("../locales/ko.json"),
            Locale::Ja => include_str!("../locales/ja.json"),
        };
        Self {
            locale,
            messages: serde_json::from_str(source).expect("locales json"),
        }
    }

    pub fn locale(&self) -> Locale {
        self.locale
    }

    /// 없는 키는 키 자체를 돌려줘 화면에서 누락이 드러나게 한다.
    pub fn t(&self, key: &str) -> String {
        self.messages
            .get(key)
            .cloned()
            .unwrap_or_else(|| key.to_string())
    }

    /// `%{name}` 자리 표시를 값으로 바꾼다.
    pub fn t_with(&self, key: &str, vars: &[(&str, &str)]) -> String {
        vars.iter().fold(self.t(key), |text, (name, value)| {
            text.replace(&format!("%{{{name}}}"), value)
        })
    }

    /// ISO8601 날짜의 날짜 부분을 로케일 형식으로 쓴다.
    /// shortcut: 서버가 내려준 시간대(Asia/Seoul)의 날짜를 그대로 쓴다. 사용자 시간대 표시가 필요해지면 바꾼다.
    pub fn format_date(&self, iso8601: &str) -> String {
        let mut parts = iso8601.get(..10).unwrap_or_default().split('-');
        match (parts.next(), parts.next(), parts.next()) {
            (Some(y), Some(m), Some(d)) if y.len() == 4 && m.len() == 2 && d.len() == 2 => {
                self.t_with("date_format", &[("y", y), ("m", m), ("d", d)])
            }
            _ => iso8601.to_string(),
        }
    }

    /// ISO8601 시각을 Rails `l(t, format: :short)`와 같은 형식(월·일·시:분)으로 쓴다.
    /// 시간대는 `format_date`와 같이 서버가 내려준 값을 그대로 쓴다.
    pub fn format_time_short(&self, iso8601: &str) -> String {
        match (
            iso8601.get(5..7),
            iso8601.get(8..10),
            iso8601.get(11..13),
            iso8601.get(14..16),
        ) {
            (Some(m), Some(d), Some(h), Some(min)) if iso8601.as_bytes().get(10) == Some(&b'T') => {
                self.t_with(
                    "time_format_short",
                    &[("m", m), ("d", d), ("h", h), ("min", min)],
                )
            }
            _ => iso8601.to_string(),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn picks_locale_from_html_lang() {
        assert_eq!(Locale::from_lang("ja"), Locale::Ja);
        assert_eq!(Locale::from_lang("ja-JP"), Locale::Ja);
        assert_eq!(Locale::from_lang("ko"), Locale::Ko);
        assert_eq!(Locale::from_lang(""), Locale::Ko);
    }

    #[test]
    fn looks_up_and_interpolates_messages() {
        let ko = I18n::new(Locale::Ko);
        assert_eq!(ko.t("nav.past_articles"), "지난 글");
        assert_eq!(
            ko.t_with("articles.count", &[("count", "3")]),
            "3개의 글이 있습니다"
        );
        assert_eq!(ko.t("no.such.key"), "no.such.key");
    }

    #[test]
    fn formats_dates_per_locale() {
        let date = "2026-11-29T23:01:02.000+09:00";
        assert_eq!(I18n::new(Locale::Ko).format_date(date), "2026년 11월 29일");
        assert_eq!(I18n::new(Locale::Ja).format_date(date), "2026年11月29日");
        assert_eq!(I18n::new(Locale::Ko).format_date("bad"), "bad");
    }

    #[test]
    fn formats_short_times_like_rails() {
        // Rails `l(t, format: :short)`의 ko·ja 출력과 같다.
        let time = "2026-03-05T09:04:08.000+09:00";
        assert_eq!(
            I18n::new(Locale::Ko).format_time_short(time),
            "03월 05일 09:04"
        );
        assert_eq!(I18n::new(Locale::Ja).format_time_short(time), "03/05 09:04");
        assert_eq!(
            I18n::new(Locale::Ko).format_time_short("2026-03-05"),
            "2026-03-05"
        );
    }

    #[test]
    fn ko_and_ja_have_the_same_keys() {
        let mut ko: Vec<_> = I18n::new(Locale::Ko).messages.into_keys().collect();
        let mut ja: Vec<_> = I18n::new(Locale::Ja).messages.into_keys().collect();
        ko.sort();
        ja.sort();
        assert_eq!(ko, ja);
    }
}
