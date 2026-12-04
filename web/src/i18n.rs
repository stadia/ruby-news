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

    /// 경과 초를 Rails `time_ago_in_words`(`distance_of_time_in_words`, 초 단위 미포함)와 같은 문구로 쓴다.
    /// shortcut: Rails의 윤년 보정을 빼서 1년 이상 지난 글의 대략/초과/거의 N년 경계가 윤일 수만큼 일찍 바뀐다(1년 미만은 같다). 정확히 맞춰야 하면 보정을 넣는다.
    pub fn time_ago(&self, seconds: i64) -> String {
        const YEAR: i64 = 525_600;
        let minutes = (seconds.abs() as f64 / 60.0).round() as i64;
        let ratio = |unit: f64| (minutes as f64 / unit).round() as i64;
        let (key, count) = match minutes {
            0 => ("less_than_x_minutes", 1),
            1..=44 => ("x_minutes", minutes),
            45..=89 => ("about_x_hours", 1),
            90..=1439 => ("about_x_hours", ratio(60.0)),
            1440..=2519 => ("x_days", 1),
            2520..=43199 => ("x_days", ratio(1440.0)),
            43200..=86399 => ("about_x_months", ratio(43200.0)),
            86400..=525599 => ("x_months", ratio(43200.0)),
            _ => match minutes % YEAR {
                0..131_400 => ("about_x_years", minutes / YEAR),
                131_400..394_200 => ("over_x_years", minutes / YEAR),
                _ => ("almost_x_years", minutes / YEAR + 1),
            },
        };
        self.t_with(&format!("time_ago.{key}"), &[("count", &count.to_string())])
    }

    /// ISO8601 시각을 Rails `l(t, format: :short)`와 같은 형식(월·일·시:분)으로 쓴다.
    /// 형식은 rails-i18n의 `time.formats.short`(ko `%m월 %d일 %H:%M`, ja `%m/%d %H:%M`)다.
    /// shortcut: 오프셋을 읽지 않고 문자열의 벽시계 값을 그대로 쓴다. 서버가 Asia/Seoul(+09:00)로
    /// 내려주는 것이 전제이며 request spec(articles_spec)이 이를 단정한다. 사용자 시간대 표시가 필요해지면 바꾼다.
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
    fn says_elapsed_time_like_rails_time_ago_in_words() {
        // 기대값은 Rails `time_ago_in_words(n.ago)`의 ko·ja 출력이다.
        let (ko, ja) = (I18n::new(Locale::Ko), I18n::new(Locale::Ja));
        let minute = 60;
        let day = 24 * 60 * minute;
        for (seconds, ko_text, ja_text) in [
            (10, "1분 미만", "1分未満"),
            (29, "1분 미만", "1分未満"),
            (30, "1분", "1分"),
            (5 * minute, "5분", "5分"),
            (44 * minute + 29, "44분", "44分"),
            (44 * minute + 30, "대략 1시간", "約1時間"),
            (50 * minute, "대략 1시간", "約1時間"),
            (3 * 60 * minute, "대략 3시간", "約3時間"),
            (1439 * minute, "대략 24시간", "約24時間"),
            (day, "1일", "1日"),
            (3 * day, "3일", "3日"),
            (40 * day, "대략 1개월", "約1ヶ月"),
            (100 * day, "3개월", "3ヶ月"),
            (400 * day, "대략 1년", "約1年"),
            (500 * day, "1년 초과", "1年以上"),
            (700 * day, "거의 2년", "2年弱"),
            (800 * day, "대략 2년", "約2年"),
        ] {
            assert_eq!(ko.time_ago(seconds), ko_text, "{seconds}s");
            assert_eq!(ja.time_ago(seconds), ja_text, "{seconds}s");
        }
        // 서버와 시계가 어긋나 미래 시각이 와도 거리로 본다(Rails도 절댓값을 쓴다).
        assert_eq!(ko.time_ago(-5 * minute), "5분");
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
        // 날짜와 시각 사이가 T가 아니면 그대로 둔다(가드).
        let ko = I18n::new(Locale::Ko);
        assert_eq!(
            ko.format_time_short("2026-03-05 09:04:08"),
            "2026-03-05 09:04:08"
        );
        // 바이트 경계가 문자 중간이어도 패닉하지 않고 그대로 둔다.
        assert_eq!(
            ko.format_time_short("2026-03-0가T09:04"),
            "2026-03-0가T09:04"
        );
        assert_eq!(ko.format_time_short(""), "");
        // 시간대는 바꾸지 않는다: 오프셋과 관계없이 문자열의 벽시계 값을 쓴다.
        assert_eq!(
            ko.format_time_short("2026-03-05T00:30:00Z"),
            "03월 05일 00:30"
        );
        assert_eq!(
            ko.format_time_short("2026-03-05T00:30:00+09:00"),
            "03월 05일 00:30"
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
