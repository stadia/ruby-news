# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class Components::Layout::MetaTags < Components::Base
  include Phlex::Rails::Helpers::ContentFor
  include Phlex::Rails::Helpers::ImageURL

  OG_LOCALES = {
    ko: "ko_KR",
    ja: "ja_JP",
    en: "en_US"
  }.freeze

  # 셸 서빙(SpaController)은 SPA index.html의 viewport를 쓰므로 끈다.
  #: (?viewport: bool) -> void
  def initialize(viewport: true)
    @viewport = viewport
  end

  def view_template
    render_meta_tags
    render_rss_link
  end

  private

  def render_meta_tags
    # user-scalable=no / maximum-scale는 저시력 사용자의 확대를 막아 접근성(WCAG 1.4.4)을
    # 위반하므로 두지 않는다. 사용자가 핀치 줌으로 확대할 수 있어야 한다.
    meta(name: "viewport", content: "width=device-width,initial-scale=1,viewport-fit=cover") if @viewport
    meta(name: "apple-mobile-web-app-capable", content: "yes")
    meta(name: "mobile-web-app-capable", content: "yes")
    meta(name: "apple-mobile-web-app-status-bar-style", content: "black-translucent")
    meta(name: "slack-app-id", content: "A0AS9BX8B7U")

    vc = view_context
    assigns = vc.assigns
    path = vc.request.path
    base = vc.request.base_url
    current_url = "#{base}#{path}"

    # 현재 로케일 번역이 없어 원문(한국어)으로 폴백된 페이지는 색인 제외.
    meta(name: "robots", content: "noindex, follow") if assigns["robots_noindex"]

    vc.set_meta_tags canonical: current_url
    page_title = content_for(:title).presence || vc.t("layout.default_title")
    # SPA 셸은 고유 설명이 없는 화면에 @page_description = nil을 넣어 공통 설명을 빼 달라고 한다.
    # 값을 정하지 않은 Rails 화면만 사이트 설명으로 폴백한다.
    page_desc = assigns.key?("page_description") ? assigns["page_description"] : vc.t("layout.default_description")
    og_image = assigns["og_image"] || image_url("og_main_#{rand(2)}.png")
    og_locale = OG_LOCALES.fetch(I18n.locale, "ko_KR")

    raw vc.display_meta_tags(
      title: page_title,
      description: page_desc,
      og: {
        title: page_title,
        description: page_desc,
        site_name: vc.t("layout.site_name"),
        image: og_image,
        type: assigns["og_type"] || "website",
        url: current_url,
        locale: og_locale
      },
      article: assigns["og_article"],
      twitter: {
        card: "summary_large_image",
        site: "@rubynewskr",
        title: page_title,
        description: page_desc,
        image: og_image
      }
    )
  end

  def render_rss_link
    link(
      rel: "alternate",
      type: "application/rss+xml",
      title: t("layout.rss_feed_title"),
      href: "/rss"
    )
  end
end
