# frozen_string_literal: true

require "test_helper"

class DeviseMailerTest < ActionMailer::TestCase
  T.unsafe(self).include(Rails.application.routes.url_helpers)

  test "confirmation_instructions renders html from phlex and keeps text part" do
    user = users(:john)
    token = "test-token"

    mail = DeviseMailer.confirmation_instructions(user, token)

    assert_equal [ user.email ], mail.to
    assert_equal I18n.t("devise.mailer.confirmation_instructions.subject"), mail.subject

    html_part = mail.html_part
    text_part = mail.text_part

    assert_not_nil html_part
    assert_not_nil text_part
    assert_includes html_part.body.to_s, "Ruby-News"
    assert_includes html_part.body.to_s, I18n.t("devise.mailer.confirmation_instructions.title")
    assert_includes html_part.body.to_s, I18n.t("devise.mailer.confirmation_instructions.greeting", recipient: user.name)
    assert_includes html_part.body.to_s, I18n.t("devise.mailer.confirmation_instructions.action")
    assert_includes html_part.body.to_s, CGI.escapeHTML(user_confirmation_url(confirmation_token: token))
    assert_includes text_part.body.to_s, user_confirmation_url(confirmation_token: token)
  end

  # 재설정 링크는 SPA 셸(/passwords/edit)이 받는다. 라우트 이름이 바뀌면 메일의 링크가 깨진다.
  test "reset_password_instructions links to the SPA password edit shell" do
    user = users(:john)

    mail = DeviseMailer.reset_password_instructions(user, "reset-token")

    assert_includes mail.body.to_s, CGI.escapeHTML("/passwords/edit?reset_password_token=reset-token")
    assert_equal "/passwords/edit?reset_password_token=reset-token", edit_user_password_path(reset_password_token: "reset-token")
  end
end
