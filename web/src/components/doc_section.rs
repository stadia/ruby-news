use leptos::prelude::*;

/// 소개·약관·개인정보처리방침 같은 정적 문서의 제목 달린 단락(Rails `Components::Home::DocSection`과 같은 마크업).
#[component]
pub fn DocSection(title: String, children: Children) -> impl IntoView {
    view! {
        <section class="space-y-4">
            <h2 class="scroll-m-20 tracking-tight text-2xl font-semibold text-accent-text mb-3">
                {title}
            </h2>
            {children()}
        </section>
    }
}
