# frozen_string_literal: true

require "test_helper"

# SPA 푸터 링크는 config/spa/config.json에 경로를 적어 넘기므로, 라우트가 바뀌면 여기서 잡는다.
class SpaConfigTest < ActiveSupport::TestCase
  CONFIG = JSON.parse(Rails.root.join("config/spa/config.json").read)

  test "footer internal links resolve to GET routes" do
    links = CONFIG.dig("footer", "social_links") + CONFIG.dig("footer", "legal_links")
    internal = links.pluck("href").select { |href| href.start_with?("/") }

    assert_not_empty internal
    internal.each do |href|
      route = Rails.application.routes.recognize_path(href, method: :get) # 없는 경로면 RoutingError

      assert_predicate route[:controller], :present?, href
    end
  end

  test "dev copy in web/ has the same footer" do
    dev = JSON.parse(Rails.root.join("web/config.json").read)

    assert_equal CONFIG["footer"], dev["footer"]
  end
end
