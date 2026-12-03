# frozen_string_literal: true
# rbs_inline: enabled

require "test_helper"

# SPA 푸터 링크는 config/spa/config.json에 경로를 적어 넘기므로, 라우트가 바뀌면 여기서 잡는다.
class SpaConfigTest < ActiveSupport::TestCase
  CONFIG = JSON.parse(Rails.root.join("config/spa/config.json").read)

  test "footer links have usable URLs and labels for both SPA locales" do
    footer = CONFIG.fetch("footer")
    legal = footer.fetch("legal_links")

    assert_not_empty legal
    (footer.fetch("social_links") + legal).each do |link|
      href = link.fetch("href")

      assert_match(%r{\A(?:/(?![/\\])|https://[^/\s])}, href)
      %w[ko ja].each do |locale|
        assert_predicate link.fetch("label").fetch(locale), :present?, "#{href} (#{locale})"
      end
    end
  end

  test "footer internal links resolve to the intended GET routes" do
    footer = CONFIG.fetch("footer")
    internal = (footer.fetch("social_links") + footer.fetch("legal_links")).pluck("href").grep(%r{\A/})
    expected = {
      "/slack/install" => { controller: "oauth", action: "install", provider: "slack" },
      "/discord/install" => { controller: "oauth", action: "install", provider: "discord" },
      "/rss" => { controller: "home", action: "rss" },
      "/privacy-policy" => { controller: "home", action: "privacy_policy" },
      "/terms" => { controller: "home", action: "terms" }
    }

    assert_equal expected.keys.sort, internal.sort
    internal.each do |href|
      route = Rails.application.routes.recognize_path(href, method: :get)

      assert_equal expected.fetch(href), route.slice(:controller, :action, :provider), href
    end
  end

  test "dev copy in web/ has the same footer" do
    dev = JSON.parse(Rails.root.join("web/config.json").read)

    assert_equal CONFIG["footer"], dev["footer"]
  end
end
