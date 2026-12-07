# frozen_string_literal: true

require "test_helper"

# 확인 메일의 링크(GET /confirmation)만 Rails에 남는다. 재전송 화면과 요청은 SPA와 /api/v1/auth/confirmation이 맡는다.
class ConfirmationsControllerTest < ActionDispatch::IntegrationTest
  test "GET show with invalid token redirects to the resend screen with the error" do
    get user_confirmation_path, params: { confirmation_token: "invalid-token" }

    assert_redirected_to new_user_confirmation_path
    assert_includes flash[:alert], I18n.t("errors.messages.invalid")
  end

  test "GET show with valid token confirms the user and redirects to login" do
    user = users(:john)
    user.update_columns(confirmed_at: nil, confirmation_token: "valid-token", confirmation_sent_at: Time.current)

    get user_confirmation_path, params: { confirmation_token: "valid-token" }

    assert_redirected_to new_user_session_path
    assert_predicate user.reload, :confirmed?
  end

  test "GET show for an already confirmed user explains and redirects to login" do
    users(:john).update_columns(confirmation_token: "used-token")

    get user_confirmation_path, params: { confirmation_token: "used-token" }

    assert_redirected_to new_user_session_path
    assert_equal I18n.t("devise.confirmations.already_confirmed"), flash[:alert]
  end
end
