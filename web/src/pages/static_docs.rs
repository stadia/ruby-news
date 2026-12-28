//! 정적 문서 화면(`/about`, `/privacy-policy`, `/terms`). 구성은 여기서 정하고 문구는 `docs.*` 키로 읽는다.
use std::sync::Arc;

use leptos::prelude::*;

use crate::components::doc_section::DocSection;
use crate::components::like_boost_buttons::is_http_url;
use crate::config::{Config, ContactLink};
use crate::i18n::I18n;

const DEFAULT_SERVICE_NAME: &str = "Ruby-News";

const PARAGRAPH: &str = "text-content-secondary leading-relaxed";
/// DESIGN.md §8(44×44px 터치 영역)과 SPA 포커스 링 관례를 따른다.
const LINK: &str = "wrap-anywhere inline-flex min-h-11 -my-1 items-center justify-center rounded-md font-medium transition-colors disabled:pointer-events-none disabled:opacity-50 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface aria-disabled:pointer-events-none aria-disabled:opacity-50 aria-disabled:cursor-not-allowed px-4 py-2 text-sm underline-offset-4 text-link hover:text-link-hover hover:underline";
const LIST_TIGHT: &str = "text-content-secondary space-y-1 list-disc list-inside";
const LIST_LOOSE: &str = "text-content-secondary space-y-2 list-disc list-inside";
const CONTACTS: &str = "text-content-secondary space-y-2";

enum Block {
    P(&'static str),
    /// 연락처 절을 가리키는 안내 단락(위 여백). 연락처를 숨기면 함께 숨기되, 설정이 덮어쓴 문구는 그린다.
    ContactNote(&'static str),
    /// 문단 중간에 굵은 글씨가 낀 단락: 앞·굵게·뒤.
    Emphasis(&'static str, &'static str, &'static str),
    List(&'static str, &'static [Item]),
    /// 연락처 목록. `config.docs.contacts`가 있으면 그것을, 없으면 기본 Mastodon(및 선택적 X)을 그린다.
    Contacts {
        include_x: bool,
    },
}

enum Item {
    Text(&'static str),
    /// 굵은 머리말 + 나머지.
    Lead(&'static str, &'static str),
}

struct Doc {
    title: &'static str,
    lead: &'static str,
    lead_class: &'static str,
    sections: &'static [(&'static str, &'static [Block])],
}

const ABOUT: Doc = Doc {
    title: "docs.about.title",
    lead: "docs.about.lead",
    lead_class: "text-lg text-content-secondary",
    sections: &[
        (
            "docs.about.s1.title",
            &[
                Block::P("docs.about.s1.p1"),
                Block::List(
                    LIST_TIGHT,
                    &[
                        Item::Text("docs.about.s1.li1"),
                        Item::Text("docs.about.s1.li2"),
                        Item::Text("docs.about.s1.li3"),
                        Item::Text("docs.about.s1.li4"),
                    ],
                ),
            ],
        ),
        (
            "docs.about.s2.title",
            &[
                Block::Emphasis(
                    "docs.about.s2.p1_before",
                    "docs.about.s2.p1_strong",
                    "docs.about.s2.p1_after",
                ),
                Block::P("docs.about.s2.p2"),
            ],
        ),
        ("docs.about.s3.title", &[Block::P("docs.about.s3.p1")]),
        (
            "docs.about.s4.title",
            &[Block::Contacts { include_x: true }],
        ),
    ],
};

const PRIVACY: Doc = Doc {
    title: "docs.privacy.title",
    lead: "docs.privacy.lead",
    lead_class: "text-sm text-content-secondary",
    sections: &[
        ("docs.privacy.s1.title", &[Block::P("docs.privacy.s1.p1")]),
        (
            "docs.privacy.s2.title",
            &[
                Block::P("docs.privacy.s2.p1"),
                Block::List(
                    LIST_LOOSE,
                    &[
                        Item::Lead("docs.privacy.s2.li1_lead", "docs.privacy.s2.li1"),
                        Item::Lead("docs.privacy.s2.li2_lead", "docs.privacy.s2.li2"),
                        Item::Lead("docs.privacy.s2.li3_lead", "docs.privacy.s2.li3"),
                    ],
                ),
            ],
        ),
        (
            "docs.privacy.s3.title",
            &[Block::List(
                LIST_TIGHT,
                &[
                    Item::Text("docs.privacy.s3.li1"),
                    Item::Text("docs.privacy.s3.li2"),
                    Item::Text("docs.privacy.s3.li3"),
                    Item::Text("docs.privacy.s3.li4"),
                ],
            )],
        ),
        ("docs.privacy.s4.title", &[Block::P("docs.privacy.s4.p1")]),
        ("docs.privacy.s5.title", &[Block::P("docs.privacy.s5.p1")]),
        ("docs.privacy.s6.title", &[Block::P("docs.privacy.s6.p1")]),
        (
            "docs.privacy.s7.title",
            &[
                Block::P("docs.privacy.s7.p1"),
                Block::List(
                    LIST_TIGHT,
                    &[
                        Item::Text("docs.privacy.s7.li1"),
                        Item::Text("docs.privacy.s7.li2"),
                        Item::Text("docs.privacy.s7.li3"),
                        Item::Text("docs.privacy.s7.li4"),
                    ],
                ),
                Block::ContactNote("docs.privacy.s7.p2"),
            ],
        ),
        (
            "docs.privacy.s8.title",
            &[Block::Contacts { include_x: false }],
        ),
        ("docs.privacy.s9.title", &[Block::P("docs.privacy.s9.p1")]),
    ],
};

const TERMS: Doc = Doc {
    title: "docs.terms.title",
    lead: "docs.terms.lead",
    lead_class: "text-sm text-content-secondary",
    sections: &[
        ("docs.terms.s1.title", &[Block::P("docs.terms.s1.p1")]),
        ("docs.terms.s2.title", &[Block::P("docs.terms.s2.p1")]),
        ("docs.terms.s3.title", &[Block::P("docs.terms.s3.p1")]),
        (
            "docs.terms.s4.title",
            &[Block::List(
                LIST_LOOSE,
                &[
                    Item::Text("docs.terms.s4.li1"),
                    Item::Text("docs.terms.s4.li2"),
                    Item::Text("docs.terms.s4.li3"),
                    Item::Text("docs.terms.s4.li4"),
                ],
            )],
        ),
        (
            "docs.terms.s5.title",
            &[Block::P("docs.terms.s5.p1"), Block::P("docs.terms.s5.p2")],
        ),
        ("docs.terms.s6.title", &[Block::P("docs.terms.s6.p1")]),
        ("docs.terms.s7.title", &[Block::P("docs.terms.s7.p1")]),
        ("docs.terms.s8.title", &[Block::P("docs.terms.s8.p1")]),
        ("docs.terms.s9.title", &[Block::P("docs.terms.s9.p1")]),
        (
            "docs.terms.s10.title",
            &[Block::Contacts { include_x: false }],
        ),
    ],
};

#[component]
pub fn AboutPage() -> impl IntoView {
    doc_view(&ABOUT)
}

#[component]
pub fn PrivacyPolicyPage() -> impl IntoView {
    doc_view(&PRIVACY)
}

#[component]
pub fn TermsPage() -> impl IntoView {
    doc_view(&TERMS)
}

fn doc_text(i18n: &I18n, config: Option<&Config>, key: &str) -> String {
    let service_name = config
        .map(|cfg| cfg.service_name.as_str())
        .unwrap_or(DEFAULT_SERVICE_NAME);
    if let Some(custom) = config.and_then(|cfg| cfg.docs.overrides.get(key)) {
        custom.replace("%{service_name}", service_name)
    } else {
        i18n.t_with(key, &[("service_name", service_name)])
    }
}

/// 설정이 `docs.contacts: []`로 연락처를 비웠는지.
fn contacts_hidden(config: Option<&Config>) -> bool {
    config
        .and_then(|cfg| cfg.docs.contacts.as_ref())
        .is_some_and(Vec::is_empty)
}

fn doc_view(doc: &'static Doc) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let config = use_context::<Arc<Config>>();
    let sections = doc
        .sections
        .iter()
        .filter(|(_, blocks)| {
            // 연락처만 있는 섹션이고 설정으로 연락처를 비웠으면 섹션 자체를 숨긴다.
            !(contacts_hidden(config.as_deref())
                && blocks
                    .iter()
                    .all(|block| matches!(block, Block::Contacts { .. })))
        })
        .zip(1..)
        .map(|((title, blocks), number)| {
            // 숨긴 절이 있어도 번호가 이어지도록 표시되는 순서로 매긴다.
            let title =
                doc_text(&i18n, config.as_deref(), title).replace("%{n}", &number.to_string());
            let blocks = blocks
                .iter()
                .map(|block| block_view(&i18n, config.as_deref(), block))
                .collect_view();
            view! { <DocSection title=title>{blocks}</DocSection> }
        })
        .collect_view();
    view! {
        // 정적 문서는 현재 한국어 원문만 제공하므로 .jp(lang="ja")에서도 스크린리더가 한국어로 읽도록 lang="ko"를 명시한다.
        <div lang="ko" class="max-w-3xl mx-auto space-y-10">
            <header class="border-b border-border-strong pb-8">
                <h1 class="scroll-m-20 tracking-tight text-3xl lg:text-4xl font-bold text-content mb-3">
                    {doc_text(&i18n, config.as_deref(), doc.title)}
                </h1>
                <p class=doc.lead_class>{doc_text(&i18n, config.as_deref(), doc.lead)}</p>
            </header>
            {sections}
        </div>
    }
}

fn block_view(i18n: &I18n, config: Option<&Config>, block: &Block) -> AnyView {
    match block {
        Block::P(key) => view! { <p class=PARAGRAPH>{doc_text(i18n, config, key)}</p> }.into_any(),
        Block::ContactNote(key)
            if contacts_hidden(config)
                && config.is_none_or(|cfg| !cfg.docs.overrides.contains_key(*key)) =>
        {
            ().into_any()
        }
        Block::ContactNote(key) => {
            view! { <p class=format!("{PARAGRAPH} mt-3")>{doc_text(i18n, config, key)}</p> }
                .into_any()
        }
        Block::Emphasis(before, strong, after) => view! {
            <p class=PARAGRAPH>
                {doc_text(i18n, config, before)}
                <strong class="text-content">{doc_text(i18n, config, strong)}</strong>
                {doc_text(i18n, config, after)}
            </p>
        }
        .into_any(),
        Block::List(class, items) => {
            let items = items
                .iter()
                .map(|item| item_view(i18n, config, item))
                .collect_view();
            view! { <ul class=*class>{items}</ul> }.into_any()
        }
        Block::Contacts { include_x } => contacts_view(i18n, config, *include_x),
    }
}

fn item_view(i18n: &I18n, config: Option<&Config>, item: &Item) -> AnyView {
    match item {
        Item::Text(key) => view! { <li>{doc_text(i18n, config, key)}</li> }.into_any(),
        Item::Lead(lead, rest) => view! {
            <li>
                <strong class="text-content">{doc_text(i18n, config, lead)}</strong>
                {doc_text(i18n, config, rest)}
            </li>
        }
        .into_any(),
    }
}

fn contact_link_view(link: &ContactLink) -> AnyView {
    let label = link.label.clone();
    let is_web = is_http_url(&link.href);
    let label = if is_web || link.href.starts_with("mailto:") {
        let rel = if link.rel_me {
            "me noopener noreferrer"
        } else {
            "noopener noreferrer"
        };
        view! {
            <a href=link.href.clone() rel=rel target=is_web.then_some("_blank") class=LINK>
                {label}
            </a>
        }
        .into_any()
    } else {
        label.into_any()
    };
    view! { <li>{link.prefix.clone()}{label}</li> }.into_any()
}

fn contacts_view(i18n: &I18n, config: Option<&Config>, include_x: bool) -> AnyView {
    if let Some(contacts) = config.and_then(|cfg| cfg.docs.contacts.as_ref()) {
        let items = contacts.iter().map(contact_link_view).collect_view();
        return view! { <ul class=CONTACTS>{items}</ul> }.into_any();
    }
    let mut defaults = vec![ContactLink {
        prefix: doc_text(i18n, config, "docs.contact.mastodon"),
        label: "@news_kr@ruby.social".to_string(),
        href: "https://ruby.social/@news_kr".to_string(),
        rel_me: true,
    }];
    if include_x {
        defaults.push(ContactLink {
            prefix: doc_text(i18n, config, "docs.contact.x"),
            label: "@rubynewskr".to_string(),
            href: "https://x.com/rubynewskr".to_string(),
            rel_me: false,
        });
    }
    let items = defaults.iter().map(contact_link_view).collect_view();
    view! { <ul class=CONTACTS>{items}</ul> }.into_any()
}
