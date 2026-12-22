# frozen_string_literal: true

require "test_helper"

class FollowingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @john = users(:john)
    @jane = users(:jane)
    @jane_actor = fedipub_actors(:jane_actor)
    @korean_user = users(:korean_user)
    @korean_actor = fedipub_actors(:korean_user_actor)
  end

  # --- Authentication ---

  test "POST create requires authentication" do
    post followings_path, params: { following: { target_actor_id: @jane_actor.id } }

    assert_redirected_to new_user_session_path
  end

  # --- new (remote follow) ---

  test "GET new redirects to actor show" do
    sign_in_as(@john)
    get new_following_path(uri: @jane_actor.federated_url)

    assert_redirected_to actor_path(@jane_actor)
  end

  # --- create ---

  test "POST create with target_actor_id creates following" do
    sign_in_as(@john)
    assert_difference "Fedipub::Following.count", 1 do
      post followings_path, params: { following: { target_actor_id: @korean_actor.id } }
    end
  end

  # --- follow ---

  test "POST follow creates following and responds with turbo_stream" do
    sign_in_as(@john)
    post follow_followings_path,
      params: { account: @korean_actor.at_address },
      as: :turbo_stream

    assert_response :success
    dom_id = Views::Followings::FollowActions.dom_id_for(@korean_actor)
    doc = Nokogiri::HTML5.fragment(response.body)
    actions_el = doc.at_css("turbo-stream[target='#{dom_id}'] template")&.inner_html

    assert_not_nil actions_el

    badge_texts = Nokogiri::HTML5.fragment(actions_el).css("##{dom_id} span").map { |el| el.text.strip }

    assert_includes badge_texts, I18n.t("followings.follow_actions.following")
  end

  test "GET lookup renders pending following badge inside follow actions" do
    following = Fedipub::Following.create!(
      actor: @john.fedipub_actor,
      target_actor: @korean_actor,
      status: :pending
    )
    following.update_column(:status, Fedipub::Following.statuses[:pending])

    sign_in_as(@john)
    get lookup_actors_path(account: @korean_actor.at_address)

    assert_response :success
    dom_id = Views::Followings::FollowActions.dom_id_for(@korean_actor)

    assert_select "##{dom_id} span", text: I18n.t("followings.follow_actions.requested")
  end

  test "POST follow responds with json" do
    sign_in_as(@john)
    post follow_followings_path,
      params: { account: @korean_actor.at_address },
      as: :json

    assert_response :created
  end

  test "POST follow with invalid account returns error" do
    sign_in_as(@john)
    post follow_followings_path,
      params: { account: "nonexistent@example.com" },
      as: :json

    assert_response :unprocessable_entity
  end

  # --- accept ---

  test "PUT accept accepts pending following" do
    following = Fedipub::Following.create!(
      actor: @korean_actor,
      target_actor: @john.fedipub_actor,
      status: :pending
    )

    sign_in_as(@john)
    put accept_following_path(following), as: :turbo_stream

    assert_response :success
    assert_includes response.body, Views::Followings::FollowActions.dom_id_for(@korean_actor)
    assert_not_includes response.body, 'target="follow-list"'
    assert_not_includes response.body, "following_row_#{following.id}"
  end

  test "PUT accept on an already accepted following does not send another Accept" do
    following = Fedipub::Following.create!(
      actor: @korean_actor,
      target_actor: @john.fedipub_actor,
      status: :accepted
    )

    sign_in_as(@john)
    assert_no_difference -> { Fedipub::Activity.where(action: "Accept").count } do
      put accept_following_path(following), as: :json
    end

    assert_response :ok
    assert_equal "accepted", response.parsed_body["status"]
  end

  # --- destroy ---

  test "DELETE destroy removes following and responds with turbo_stream" do
    following = Fedipub::Following.create!(
      actor: @john.fedipub_actor,
      target_actor: @korean_actor
    )

    sign_in_as(@john)
    delete following_path(following), as: :turbo_stream

    assert_response :success
    assert_includes response.body, Views::Followings::FollowActions.dom_id_for(@korean_actor)
    assert_not_includes response.body, 'target="follow-list"'
    assert_not_includes response.body, "following_row_#{following.id}"
  end

  test "DELETE destroy responds with json" do
    following = Fedipub::Following.create!(
      actor: @john.fedipub_actor,
      target_actor: @korean_actor
    )

    sign_in_as(@john)
    delete following_path(following), as: :json

    assert_response :no_content
  end
end
