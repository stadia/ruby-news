# frozen_string_literal: true

require "test_helper"

class PushNotificationsPromptModalTest < ActiveSupport::TestCase
  test "설정 버튼이 primary 텍스트 색상을 덮어쓰지 않는다" do
    source = Rails.root.join("app/components/push_notifications/prompt_modal.rb").read

    assert_not_includes source, "text-link"
    assert_not_includes source, "hover:text-link-hover"
  end

  test "설정 버튼이 분할형 모달의 모서리를 둥글게 만들지 않는다" do
    source = Rails.root.join("app/components/push_notifications/prompt_modal.rb").read

    assert_includes source, "class: \"w-full font-semibold rounded-none\""
  end

  test "활성화와 닫기 버튼에 텍스트를 렌더링한다" do
    html = ApplicationController.render(Components::PushNotifications::PromptModal.new, layout: false)
    doc = Nokogiri::HTML5.fragment(html)

    enable_button = doc.at_css("button[data-action='click->push-notifications#enable']")
    dismiss_button = doc.at_css("button[data-action='click->push-notifications#dismiss']")

    assert_equal I18n.t("push_notifications.prompt_modal.enable"), enable_button&.text&.strip
    assert_equal I18n.t("push_notifications.prompt_modal.later"), dismiss_button&.text&.strip
  end
end
