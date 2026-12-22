# frozen_string_literal: true

require "test_helper"

class RubyUIAlertDialogTest < ActiveSupport::TestCase
  test "AlertDialogAction이 블록 텍스트를 렌더링한다" do
    html = RubyUI::AlertDialogAction.new.call { "확인" }
    doc = Nokogiri::HTML5.fragment(html)

    assert_equal "확인", doc.at_css("button")&.text&.strip
  end

  test "AlertDialogCancel이 블록 텍스트를 렌더링한다" do
    html = RubyUI::AlertDialogCancel.new.call { "취소" }
    doc = Nokogiri::HTML5.fragment(html)

    assert_equal "취소", doc.at_css("button")&.text&.strip
  end

  test "RubyUI::Base.new에 블록을 직접 넘기면 ArgumentError를 발생시킨다" do
    error = assert_raises(ArgumentError) do
      RubyUI::Button.new { "확인" }
    end

    assert_includes error.message, "RubyUI::Button.new"
  end
end
