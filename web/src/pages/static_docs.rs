//! 정적 문서 화면(`/about`, `/privacy-policy`, `/terms`). 구성은 여기서 정하고 문구는 `docs.*` 키로 읽는다.
use std::sync::Arc;

use leptos::prelude::*;

use crate::components::doc_section::DocSection;
use crate::i18n::I18n;

const PARAGRAPH: &str = "text-content-secondary leading-relaxed";
/// DESIGN.md §8(44×44px 터치 영역)과 SPA 포커스 링 관례를 따른다.
const LINK: &str = "whitespace-nowrap inline-flex min-h-11 -my-1 items-center justify-center rounded-md font-medium transition-colors disabled:pointer-events-none disabled:opacity-50 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-brand focus-visible:ring-offset-2 focus-visible:ring-offset-surface aria-disabled:pointer-events-none aria-disabled:opacity-50 aria-disabled:cursor-not-allowed px-4 py-2 text-sm underline-offset-4 text-link hover:text-link-hover hover:underline";
const LIST_TIGHT: &str = "text-content-secondary space-y-1 list-disc list-inside";
const LIST_LOOSE: &str = "text-content-secondary space-y-2 list-disc list-inside";
const CONTACTS: &str = "text-content-secondary space-y-2";

enum Block {
    P(&'static str),
    /// 목록 뒤에 붙는 안내 단락(위 여백).
    Note(&'static str),
    /// 문단 중간에 굵은 글씨가 낀 단락: 앞·굵게·뒤.
    Emphasis(&'static str, &'static str, &'static str),
    List(&'static str, &'static [Item]),
}

enum Item {
    Text(&'static str),
    /// 굵은 머리말 + 나머지.
    Lead(&'static str, &'static str),
    Mastodon,
    X,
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
            &[Block::List(CONTACTS, &[Item::Mastodon, Item::X])],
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
                Block::Note("docs.privacy.s7.p2"),
            ],
        ),
        (
            "docs.privacy.s8.title",
            &[Block::List(CONTACTS, &[Item::Mastodon])],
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
            &[Block::List(CONTACTS, &[Item::Mastodon])],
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

fn doc_view(doc: &'static Doc) -> impl IntoView {
    let i18n = expect_context::<Arc<I18n>>();
    let sections = doc
        .sections
        .iter()
        .map(|(title, blocks)| {
            let blocks = blocks
                .iter()
                .map(|block| block_view(&i18n, block))
                .collect_view();
            view! { <DocSection title=i18n.t(title)>{blocks}</DocSection> }
        })
        .collect_view();
    view! {
        // 정적 문서는 현재 한국어 원문만 제공하므로 .jp(lang="ja")에서도 스크린리더가 한국어로 읽도록 lang="ko"를 명시한다.
        <div lang="ko" class="max-w-3xl mx-auto space-y-10">
            <header class="border-b border-border-strong pb-8">
                <h1 class="scroll-m-20 tracking-tight text-3xl lg:text-4xl font-bold text-content mb-3">
                    {i18n.t(doc.title)}
                </h1>
                <p class=doc.lead_class>{i18n.t(doc.lead)}</p>
            </header>
            {sections}
        </div>
    }
}

fn block_view(i18n: &I18n, block: &Block) -> AnyView {
    match block {
        Block::P(key) => view! { <p class=PARAGRAPH>{i18n.t(key)}</p> }.into_any(),
        Block::Note(key) => {
            view! { <p class=format!("{PARAGRAPH} mt-3")>{i18n.t(key)}</p> }.into_any()
        }
        Block::Emphasis(before, strong, after) => view! {
            <p class=PARAGRAPH>
                {i18n.t(before)}
                <strong class="text-content">{i18n.t(strong)}</strong>
                {i18n.t(after)}
            </p>
        }
        .into_any(),
        Block::List(class, items) => {
            let items = items
                .iter()
                .map(|item| item_view(i18n, item))
                .collect_view();
            view! { <ul class=*class>{items}</ul> }.into_any()
        }
    }
}

fn item_view(i18n: &I18n, item: &Item) -> AnyView {
    match item {
        Item::Text(key) => view! { <li>{i18n.t(key)}</li> }.into_any(),
        Item::Lead(lead, rest) => view! {
            <li>
                <strong class="text-content">{i18n.t(lead)}</strong>
                {i18n.t(rest)}
            </li>
        }
        .into_any(),
        Item::Mastodon => view! {
            <li>
                {i18n.t("docs.contact.mastodon")}
                <a href="https://ruby.social/@news_kr" rel="me" target="_blank" class=LINK>
                    "@news_kr@ruby.social"
                </a>
            </li>
        }
        .into_any(),
        Item::X => view! {
            <li>
                {i18n.t("docs.contact.x")}
                <a href="https://x.com/rubynewskr" target="_blank" rel="noopener noreferrer" class=LINK>
                    "@rubynewskr"
                </a>
            </li>
        }
        .into_any(),
    }
}
