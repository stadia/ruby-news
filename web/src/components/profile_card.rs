//! 프로필 카드(Rails `Views::Profiles::Show#profile_card`): 배너 → 아바타 → 이름·@username →
//! (본인) 설정·팔로우 검색 → 팔로워·팔로잉 수 → (actor가 있으면) fediverse 배지.
//! 팔로우 검색·수·배지는 `config.features.federation`이 켜져 있을 때만 그린다.

use std::sync::Arc;

use leptos::prelude::*;

use crate::api::encode_component;
use crate::components::ui::UserAvatar;
use crate::config::Config;
use crate::i18n::I18n;
use crate::types::Profile;

// Rails 링크 모양에 터치 기기 44px 누름 영역을 더했다.
const MUTED_LINK: &str = "inline-flex min-h-11 items-center gap-1 pointer-fine:min-h-0 text-sm text-content-muted hover:text-content transition-colors";

/// Mastodon 로고(Rails `fediverse_badge`와 같은 path).
const MASTODON: &str = "M23.268 5.313c-.35-2.578-2.617-4.61-5.304-5.004C17.51.242 15.792 0 11.813 0h-.03c-3.98 0-4.835.242-5.288.309C3.882.692 1.496 2.518.917 5.127.64 6.412.61 7.837.661 9.143c.074 1.874.088 3.745.26 5.611.118 1.24.325 2.47.62 3.68.55 2.237 2.777 4.098 4.96 4.857 2.336.792 4.849.923 7.256.38.265-.061.527-.132.786-.213.585-.184 1.27-.39 1.774-.753a.057.057 0 0 0 .023-.043v-1.809a.052.052 0 0 0-.02-.041.053.053 0 0 0-.046-.01 20.282 20.282 0 0 1-4.709.545c-2.73 0-3.463-1.284-3.674-1.818a5.593 5.593 0 0 1-.319-1.433.056.056 0 0 1 .017-.043.051.051 0 0 1 .043-.017c1.513.359 3.072.538 4.657.546 1.828 0 2.298-.081 3.09-.143 1.897-.149 3.566-.867 3.772-1.531.334-1.076.61-3.495.61-3.495 0-.732-.005-1.603-.05-2.447-.041-.832-.126-1.62-.333-2.377z";

/// 프로필 화면 경로(`/@<인코딩>/<suffix>`). 본인 전용 탭도 같은 규칙이다.
pub fn profile_href(username: &str, suffix: &str) -> String {
    format!("/@{}{suffix}", encode_component(username))
}

#[component]
pub fn ProfileCard(profile: Profile) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let federation = expect_context::<Arc<Config>>().features.federation;
    // Rails `initials`처럼 이름이 비면 username 머리글자를 쓴다.
    let avatar_name = Some(profile.name.clone())
        .filter(|name| !name.is_empty())
        .unwrap_or_else(|| profile.username.clone());
    let own_links = profile.own.then(|| {
        view! {
            <div class="flex items-center gap-3 mt-2 lg:justify-center">
                <a href="/account/edit" rel="external" class=format!("{MUTED_LINK} mt-2")>{i18n.t("profiles.show.settings")}</a>
                {federation.then(|| view! {
                    <span aria-hidden="true" class="text-content-disabled">"·"</span>
                    <a href="/actors/lookup" rel="external" class=format!("{MUTED_LINK} mt-2")>{i18n.t("profiles.show.find_follow")}</a>
                })}
            </div>
        }
    });
    // 본인 전용 탭이라 본인에게는 클라이언트 이동, 남에게는 서버가 프로필로 돌려보내도록 전체 로드한다.
    let external = (!profile.own).then_some("external");
    let count_link = |suffix: &str, count: u64, label: String| {
        view! {
            <a href=profile_href(&profile.username, suffix) rel=external class=MUTED_LINK>
                <span class="font-semibold text-content">{count.to_string()}</span>
                {label}
            </a>
        }
    };
    let counts = federation.then(|| view! {
        <div data-profile-counts="" class="flex flex-wrap items-center gap-x-4 mt-2 lg:justify-center">
            {count_link("/followers", profile.followers_count, i18n.t("profiles.show.followers_suffix"))}
            {count_link("/following", profile.following_count, i18n.t("profiles.show.following_suffix"))}
        </div>
    });
    let handle = profile
        .fediverse_handle
        .as_ref()
        .filter(|_| federation)
        .cloned();
    let fediverse = handle.map(|handle| {
        view! {
            <div class="items-center px-0 pt-6 pb-0 border-t border-border-subtle/60">
                <div data-fediverse="" class="flex flex-col sm:flex-row sm:items-center lg:flex-col lg:items-center gap-3">
                    <div class="flex items-center gap-2 text-content-muted">
                        <svg aria-hidden="true" class="w-5 h-5 shrink-0" fill="currentColor" viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg">
                            <path d=MASTODON></path>
                        </svg>
                        <span class="font-mono text-sm text-content-secondary wrap-anywhere">{handle}</span>
                    </div>
                </div>
            </div>
        }
    });

    view! {
        // 1024px 이상은 프로필 화면 오른쪽 칸에 상단 고정하고 내용을 가운데로 모은다(Stitch 시안, #1329).
        // 창 높이가 36rem 미만이면 고정하지 않는다: 카드(본인 약 415px)+top 88px이 창을 넘으면 아래쪽이 목록 끝까지 가려진다.
        <div class="rounded-2xl border border-border-subtle bg-app/40 text-content shadow-2xl overflow-hidden lg:[@media(min-height:36rem)]:sticky lg:top-22 lg:col-start-2 lg:row-start-1 lg:border-border-strong lg:shadow-sm">
            <div class="h-24 bg-linear-to-r from-brand-strong/30 to-surface/50 border-b border-border-subtle"></div>
            <div class="px-6 pb-8 sm:px-10 sm:pb-10">
                <div class="flex flex-col sm:flex-row items-center sm:items-end lg:flex-col lg:items-center gap-6 -mt-12 mb-8">
                    <span class="inline-flex shrink-0 rounded-full bg-app ring-4 ring-app shadow-xl">
                        <UserAvatar name=avatar_name.clone() src=profile.avatar_url.clone() size="size-24" text="text-3xl" />
                    </span>
                    <div class="text-center sm:text-left lg:text-center max-w-full pb-1">
                        <h1 class="text-3xl font-bold text-content tracking-tight wrap-anywhere">{avatar_name}</h1>
                        <p class="text-content-muted font-mono text-sm mt-1 wrap-anywhere">{format!("@{}", profile.username)}</p>
                        {own_links}
                        {counts}
                    </div>
                </div>
                {fediverse}
            </div>
        </div>
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn profile_href_encodes_the_username_but_keeps_dots() {
        assert_eq!(profile_href("ruby.kr", "/followers"), "/@ruby.kr/followers");
        assert_eq!(profile_href("한", ""), "/@%ED%95%9C");
    }
}
