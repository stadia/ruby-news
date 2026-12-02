# frozen_string_literal: true
# rbs_inline: enabled

require "test_helper"

class Users::SessionsControllerTest < ActionDispatch::IntegrationTest
  test "GET new renders sign in page without resend confirmation link" do
    Configs::GoogleOauth.stub(:configured?, true) do
      Configs::AppleOauth.stub(:configured?, true) do
        Configs::GithubOauth.stub(:configured?, true) do
          get new_user_session_path

          assert_response :success
          assert_select "a[href='#{new_user_confirmation_path}']", count: 0
          assert_select "form[action='#{user_google_oauth2_omniauth_authorize_path}'] button", text: I18n.t("sessions.new.continue_with_google")
          assert_select "form[action='#{user_apple_omniauth_authorize_path}'] button", text: I18n.t("sessions.new.continue_with_apple")
          assert_select "form[action='#{user_github_omniauth_authorize_path}'] button", text: I18n.t("sessions.new.continue_with_github")
        end
      end
    end
  end

  test "GET new renders english oauth button labels when locale is en" do
    Configs::GoogleOauth.stub(:configured?, true) do
      Configs::AppleOauth.stub(:configured?, true) do
        Configs::GithubOauth.stub(:configured?, true) do
          host! "localhost"

          get new_user_session_path, headers: { "HTTP_ACCEPT_LANGUAGE" => "en-US,en;q=0.9" }

          assert_response :success
          assert_select "form[action='#{user_google_oauth2_omniauth_authorize_path}'] button", text: "Continue with Google"
          assert_select "form[action='#{user_apple_omniauth_authorize_path}'] button", text: "Continue with Apple"
          assert_select "form[action='#{user_github_omniauth_authorize_path}'] button", text: "Continue with GitHub"
        end
      end
    end
  end

  test "POST create with unconfirmed user shows resend confirmation link" do
    user = users(:john)
    user.update!(confirmed_at: nil)

    post user_session_path, params: {
      user: { email: user.email, password: "password" }
    }
    follow_redirect!

    assert_response :success
    assert_equal I18n.t("devise.failure.unconfirmed"), flash[:alert]
    assert_select "a[href='#{new_user_confirmation_path}']", text: I18n.t("sessions.new.resend_confirmation")
  end

  test "GET new redirects to root for already signed in user" do
    user = users(:john)
    sign_in_as(user)

    get new_user_session_path

    assert_redirected_to root_url
  end

  test "POST create signs in user with valid credentials" do
    user = users(:john)

    post user_session_path, params: {
      user: { email: user.email, password: "password" }
    }

    assert_redirected_to root_url
  end

  test "로그인 후 같은 출처의 원래 경로와 쿼리 및 앵커로 복귀한다" do
    target = "/articles/ruby-3-4-features?search=ruby#comments"
    get new_user_session_path, params: { return_to: target }
    post user_session_path, params: { user: { email: users(:john).email, password: "password" } }

    assert_redirected_to target
  end

  test "로그인 복귀 대상이 외부 주소이면 기본 경로로 이동한다" do
    [ "https://example.net/articles", "//example.net/articles", "/\\example.net/articles" ].each do |target|
      reset!
      get new_user_session_path, params: { return_to: target }
      post user_session_path, params: { user: { email: users(:john).email, password: "password" } }

      assert_redirected_to root_url
    end
  end

  test "POST create fails with invalid credentials" do
    post user_session_path, params: {
      user: { email: "wrong@example.com", password: "wrongpassword" }
    }

    assert_response :unprocessable_entity
  end
end
