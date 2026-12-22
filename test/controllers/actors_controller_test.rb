# test/controllers/actors_controller_test.rb
# frozen_string_literal: true

require "test_helper"

class ActorsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @actor = fedipub_actors(:john_actor)
  end

  test "GET show returns 200" do
    get actor_path(@actor)

    assert_response :success
  end

  test "GET show returns JSON" do
    get actor_path(@actor), as: :json

    assert_response :success
    json = JSON.parse(response.body)

    assert json.key?("username")
  end

  test "GET show returns 410 for tombstoned actor" do
    @actor.update!(tombstoned_at: Time.current)
    get actor_path(@actor)

    assert_response :gone
    assert_select "h1", text: "410 Gone"
  end

  test "GET show returns 410 JSON for tombstoned actor" do
    @actor.update!(tombstoned_at: Time.current)
    get actor_path(@actor), as: :json

    assert_response :gone
    json = JSON.parse(response.body)

    assert_equal "Gone", json["error"]
  end

  test "GET lookup finds actor by account" do
    get lookup_actors_path(account: @actor.at_address)

    assert_response :success
  end

  test "GET lookup renders turbo stream-enabled follow form for signed-in user" do
    sign_in_as(users(:jane))

    get lookup_actors_path(account: @actor.at_address)

    assert_response :success
    assert_includes response.body, %(action="#{follow_followings_path}")
    assert_includes response.body, %(data-turbo-stream="true")
  end

  test "GET lookup returns 404 for unknown account" do
    get lookup_actors_path(account: "nonexistent@example.com")

    assert_response :not_found
  end

  test "GET lookup without account renders lookup form" do
    get lookup_actors_path

    assert_response :success
    assert_select "h1", text: I18n.t("actors.lookup.heading")
    assert_select "input[name='account'][placeholder='#{I18n.t("helpers.placeholder.actor.account")}']"
    assert_select "label[for='account']", text: I18n.t("actors.lookup.account_label")
    assert_select "#main-content button[type='submit']", text: I18n.t("actors.lookup.submit")
  end
end
