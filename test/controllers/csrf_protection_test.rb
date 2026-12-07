# frozen_string_literal: true

require "test_helper"

# 테스트 환경은 기본적으로 `allow_forgery_protection = false`라 CSRF 동작이
# 관찰되지 않는다. 이 테스트는 요청 단위로 보호를 켜고, `skip_before_action`의
# `if:`/`only:` 조합이 OR로 평가되어 HTML POST까지 면제되는 회귀를 막는다.
class CsrfProtectionTest < ActionDispatch::IntegrationTest
  setup do
    @original_allow_forgery_protection = ActionController::Base.allow_forgery_protection
    ActionController::Base.allow_forgery_protection = true
  end

  teardown do
    ActionController::Base.allow_forgery_protection = @original_allow_forgery_protection
  end

  test "CSRF 토큰 없는 JSON 로그인 POST는 허용된다" do
    user = users(:john)

    post api_v1_auth_login_path,
         params: { user: { email: user.email, password: "password" } },
         as: :json

    assert_response :success
  end

  test "CSRF 토큰 없는 HTML API 로그인 POST는 거부된다" do
    user = users(:john)

    post api_v1_auth_login_path,
         params: { user: { email: user.email, password: "password" } }

    assert_response :unprocessable_entity
  end

  test "CSRF 토큰 없는 JSON 비밀번호 재설정 PUT은 허용되고 HTML PUT은 거부된다" do
    params = { user: { reset_password_token: "bogus", password: "newpassword1", password_confirmation: "newpassword1" } }

    put api_v1_auth_password_path, params: params, as: :json

    assert_response :unprocessable_entity
    assert_equal "validation_failed", response.parsed_body["error"]

    put api_v1_auth_password_path, params: params

    assert_response :unprocessable_entity
    assert_not_equal "application/json", response.media_type
  end

  test "CSRF 토큰 없는 JSON 가입 POST는 허용되고 HTML POST는 거부된다" do
    params = { user: { username: "csrfuser", email: "csrf@example.com", name: "씨씨", password: "password123", password_confirmation: "password123" } }

    post api_v1_auth_signup_path, params: params, as: :json

    assert_response :created

    post api_v1_auth_signup_path, params: params.deep_merge(user: { email: "csrf2@example.com", username: "csrfuser2" })

    assert_response :unprocessable_entity
    assert_nil User.find_by(email: "csrf2@example.com")
  end

  test "CSRF 토큰 없는 JSON OAuth 가입 POST는 허용되고 HTML POST는 거부된다" do
    OmniAuth.config.test_mode = true
    OmniAuth.config.mock_auth[:google_oauth2] = OmniAuth::AuthHash.new(
      provider: "google_oauth2", uid: "google-csrf-1",
      info: { email: "oauth-csrf@example.com", name: "Oauth Csrf", email_verified: true }
    )

    Configs::GoogleOauth.stub(:configured?, true) do
      get user_google_oauth2_omniauth_callback_path
    end

    assert_no_difference "User.count" do
      post api_v1_auth_oauth_signup_path, params: { user: { username: "oauthcsrf" } }
    end
    assert_response :unprocessable_entity

    assert_difference "User.count", 1 do
      post api_v1_auth_oauth_signup_path, params: { user: { username: "oauthcsrf" } }, as: :json
    end
    assert_response :created
  ensure
    OmniAuth.config.test_mode = false
    OmniAuth.config.mock_auth[:google_oauth2] = nil
  end

  test "JSON format suffix does not bypass CSRF for form encoded API login" do
    user = users(:john)

    post "#{api_v1_auth_login_path}.json",
         params: { user: { email: user.email, password: "password" } }

    assert_response :unprocessable_entity
  end

  test "본문 없는 익명 API 로그아웃은 CSRF 검증 없이 허용된다" do
    delete api_v1_auth_logout_path

    assert_response :no_content
  end

  test "CSRF 토큰 없는 세션 쿠키 로그아웃은 거부된다" do
    user = users(:john)

    post api_v1_auth_login_path,
         params: { user: { email: user.email, password: "password" } },
         as: :json

    delete api_v1_auth_logout_path

    assert_response :unprocessable_entity
  end

  test "본문 없는 Bearer API 로그아웃은 CSRF 검증 없이 허용된다" do
    user = users(:john)

    post api_v1_auth_login_path,
         params: { user: { email: user.email, password: "password" } },
         as: :json
    token = response.headers["Authorization"]
    cookies.to_hash.keys.each { |key| cookies.delete(key) }

    delete api_v1_auth_logout_path, headers: { "Authorization" => token }

    assert_response :no_content
    assert_equal 0, user.refresh_tokens.active.count
  end

  test "세션 쿠키만 있는 HTML API 좋아요 POST는 거부된다" do
    user = users(:john)
    article = articles(:ruby_article)

    post api_v1_auth_login_path,
         params: { user: { email: user.email, password: "password" } },
         as: :json

    post api_v1_article_like_path(article), params: { likeable_type: "Article" }

    assert_response :unprocessable_entity
    assert_not user.reload.likes?(article)
  end

  test "세션 쿠키만 있는 HTML API 부스트 POST는 거부된다" do
    user = users(:john)
    article = articles(:ruby_article)

    post api_v1_auth_login_path,
         params: { user: { email: user.email, password: "password" } },
         as: :json

    post api_v1_article_boost_path(article), params: { boostable_type: "Article" }

    assert_response :unprocessable_entity
    assert_not user.reload.boosts?(article)
  end

  test "JSON API 좋아요 POST는 CSRF 검증 없이 허용된다" do
    user = users(:john)
    article = articles(:ruby_article)

    post api_v1_auth_login_path,
         params: { user: { email: user.email, password: "password" } },
         as: :json
    token = response.headers["Authorization"]

    post api_v1_article_like_path(article),
         params: { likeable_type: "Article" },
         headers: { "Authorization" => token },
         as: :json

    assert_response :created
    assert user.reload.likes?(article)
  end

  test "본문 없는 Bearer API 좋아요 취소는 CSRF 검증 없이 허용된다" do
    user = users(:john)
    article = articles(:ruby_article)
    user.like!(article)

    post api_v1_auth_login_path,
         params: { user: { email: user.email, password: "password" } },
         as: :json
    token = response.headers["Authorization"]
    cookies.to_hash.keys.each { |key| cookies.delete(key) }

    delete api_v1_article_like_path(article), headers: { "Authorization" => token }

    assert_response :success
    assert_not user.reload.likes?(article)
  end

  test "본문 없는 Bearer API 부스트 취소는 CSRF 검증 없이 허용된다" do
    user = users(:john)
    article = articles(:ruby_article)
    user.boost!(article)

    post api_v1_auth_login_path,
         params: { user: { email: user.email, password: "password" } },
         as: :json
    token = response.headers["Authorization"]
    cookies.to_hash.keys.each { |key| cookies.delete(key) }

    delete api_v1_article_boost_path(article), headers: { "Authorization" => token }

    assert_response :success
    assert_not user.reload.boosts?(article)
  end

  test "만료·무효 Bearer의 본문 없는 DELETE는 401 JSON으로 거부된다" do
    article = articles(:ruby_article)

    delete api_v1_article_like_path(article), headers: { "Authorization" => "Bearer invalid.token.value" }

    assert_response :unauthorized
    assert_equal "unauthorized", JSON.parse(response.body)["error"]
  end
end
