# frozen_string_literal: true

require "test_helper"

class Users::RegistrationsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @user = users(:john)
    @avatar_path = Rails.root.join("public/apple-touch-icon.png")
  end

  test "세션 없이 계정 삭제를 요청하면 계정을 유지하고 로그인으로 리다이렉트한다" do
    assert_no_difference "User.count" do
      delete user_registration_path
    end

    assert_redirected_to new_user_session_path
  end

  test "DELETE destroy deletes account and redirects to root" do
    sign_in_as(@user)

    assert_difference("User.count", -1) do
      delete user_registration_path
    end

    assert_redirected_to root_path
  end

  test "GET fedipub server actor는 프로필 icon url을 노출한다" do
    @user.avatar.attach(io: File.open(@avatar_path), filename: "avatar.png", content_type: "image/png")

    get fedipub.server_actor_path(@user.fedipub_actor), headers: { "Accept" => "application/activity+json" }

    assert_response :success
    json = JSON.parse(response.body)

    assert_equal "Image", json.dig("icon", "type")
    assert_match %r{\Ahttp://example\.com/rails/active_storage/disk/}, json.dig("icon", "url")
  end
end
