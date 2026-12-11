# frozen_string_literal: true

require "test_helper"

class Madmin::NotificationChannelsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @channel = notification_channels(:acme_slack)
  end

  test "관리자가 아니면 목록과 변경 액션을 실행할 수 없다" do
    sign_in_as users(:john)

    get madmin_notification_channels_path

    assert_response :forbidden

    patch madmin_notification_channel_path(@channel), params: { notification_channel: { status: "inactive" } }

    assert_response :forbidden
    assert_equal "active", @channel.reload.status

    put allow_channel_change_madmin_notification_channel_path(@channel)

    assert_response :forbidden
    assert_not @channel.reload.channel_change_allowed?

    put discard_madmin_notification_channel_path(@channel)

    assert_response :forbidden
    assert_predicate @channel.reload, :kept?

    delete madmin_notification_channel_path(notification_channels(:acme_discord))

    assert_response :forbidden
    assert NotificationChannel.exists?(notification_channels(:acme_discord).id)
  end

  test "목록은 Slack·Discord 채널을 함께 보이고 webhook URL을 싣지 않는다" do
    sign_in_as users(:admin)

    get madmin_notification_channels_path

    assert_response :success
    assert_select "tbody a[href=?]", madmin_notification_channel_path(@channel)
    assert_select "tbody a[href=?]", madmin_notification_channel_path(notification_channels(:acme_discord))
    assert_not_includes response.body, "hooks.slack.com"
    assert_not_includes response.body, "discord.com/api/webhooks"
  end

  test "상세는 Slack·Discord 채널 모두 오류 블록이나 webhook URL을 싣지 않는다" do
    sign_in_as users(:admin)

    get madmin_notification_channel_path(@channel)

    assert_response :success
    assert_select ".error", 0
    assert_not_includes response.body, "hooks.slack.com"

    get madmin_notification_channel_path(notification_channels(:acme_discord))

    assert_response :success
    assert_select ".error", 0
    assert_not_includes response.body, "discord.com/api/webhooks"
  end

  test "검색은 webhook URL 토큰으로 채널을 찾지 않는다" do
    sign_in_as users(:admin)

    get madmin_notification_channels_path, params: { q: "EXAMPLE/REDACTED" }

    assert_response :success
    assert_select "tbody a[href=?]", madmin_notification_channel_path(@channel), 0
    assert_select "tbody a[href=?]", madmin_notification_channel_path(notification_channels(:acme_discord)), 0
  end

  test "수정 폼은 Slack과 Discord 모두 notification_channel scope로 status 필드를 렌더링한다" do
    sign_in_as users(:admin)

    [ @channel, notification_channels(:acme_discord) ].each do |channel|
      get edit_madmin_notification_channel_path(channel)

      assert_response :success
      assert_select "select[name='notification_channel[status]']"
    end
  end

  test "수정 폼은 status만 바꾼다" do
    sign_in_as users(:admin)

    patch madmin_notification_channel_path(@channel),
          params: { notification_channel: { status: "inactive", channel_id: "CHACKED", webhook_url: "https://evil.example/x" } }

    assert_redirected_to madmin_notification_channel_path(@channel)
    @channel.reload

    assert_equal "inactive", @channel.status
    assert_equal "CNEWS1", @channel.channel_id
    assert_equal "https://hooks.slack.com/services/EXAMPLE/REDACTED", @channel.webhook_url
  end

  test "폐기하고 복원한다" do
    sign_in_as users(:admin)
    @channel.allow_channel_change!

    put discard_madmin_notification_channel_path(@channel)

    assert_redirected_to madmin_notification_channel_path(@channel)
    assert_predicate @channel.reload, :discarded?

    get madmin_notification_channel_path(@channel)

    assert_response :success
    assert_select "form[action=?]", restore_madmin_notification_channel_path(@channel)
    assert_select "form[action=?]", allow_channel_change_madmin_notification_channel_path(@channel), 0

    put restore_madmin_notification_channel_path(@channel)

    assert_redirected_to madmin_notification_channel_path(@channel)
    assert_predicate @channel.reload, :kept?
    assert_not @channel.channel_change_allowed?
  end

  test "이미 폐기되거나 복원된 채널에 같은 액션을 다시 요청하면 alert로 안내한다" do
    sign_in_as users(:admin)

    put restore_madmin_notification_channel_path(@channel)

    assert_redirected_to madmin_notification_channel_path(@channel)
    assert_predicate flash[:alert], :present?

    @channel.discard!
    put discard_madmin_notification_channel_path(@channel)

    assert_redirected_to madmin_notification_channel_path(@channel)
    assert_predicate flash[:alert], :present?
  end

  test "채널 교체를 허용하고 취소한다" do
    sign_in_as users(:admin)

    put allow_channel_change_madmin_notification_channel_path(@channel)

    assert_redirected_to madmin_notification_channel_path(@channel)
    assert_predicate @channel.reload, :channel_change_allowed?

    get madmin_notification_channel_path(@channel)

    assert_response :success
    assert_select "form[action=?]", allow_channel_change_madmin_notification_channel_path(@channel), 0
    assert_select "form[action=?]", revoke_channel_change_madmin_notification_channel_path(@channel)

    put revoke_channel_change_madmin_notification_channel_path(@channel)

    assert_redirected_to madmin_notification_channel_path(@channel)
    assert_not @channel.reload.channel_change_allowed?
  end

  test "폐기된 채널에는 채널 교체를 허용할 수 없다" do
    sign_in_as users(:admin)
    @channel.discard!

    put allow_channel_change_madmin_notification_channel_path(@channel)

    assert_redirected_to madmin_notification_channel_path(@channel)
    assert_predicate flash[:alert], :present?
    assert_not @channel.reload.channel_change_allowed?
  end

  test "발송 기록이 있는 채널은 지우지 않고 안내한다" do
    sign_in_as users(:admin)

    assert_no_difference "NotificationChannel.count" do
      delete madmin_notification_channel_path(@channel)
    end

    assert_response :see_other
    assert_includes flash[:alert], "발송 기록"
  end

  test "발송 기록이 없는 채널은 삭제한다" do
    sign_in_as users(:admin)

    assert_difference "NotificationChannel.count", -1 do
      delete madmin_notification_channel_path(notification_channels(:acme_discord))
    end

    assert_redirected_to madmin_notification_channels_path
  end

  test "display_name은 channel_name 앞의 #을 중복하지 않는다" do
    channel = SlackChannel.new(name: "Acme", channel_name: "#general")

    assert_equal "Acme #general", NotificationChannelResource.display_name(channel)
  end

  test "새로 만들기는 연동으로만 생기므로 목록으로 돌려보낸다" do
    sign_in_as users(:admin)

    get new_madmin_notification_channel_path

    assert_redirected_to madmin_notification_channels_path
    assert_includes flash[:alert], "연동"
    assert_raises(ActionController::RoutingError) do
      Rails.application.routes.recognize_path(madmin_notification_channels_path, method: :post)
    end
  end

  test "복원 뒤 허용 정리가 실패하면 복원도 되돌린다" do
    sign_in_as users(:admin)
    @channel.allow_channel_change!
    @channel.discard!
    record = NotificationChannel.find(@channel.id)
    record.define_singleton_method(:revoke_channel_change!) { raise ActiveRecord::RecordInvalid }

    NotificationChannel.stub(:find, record) do
      put restore_madmin_notification_channel_path(@channel)
    end

    assert_redirected_to madmin_notification_channel_path(@channel)
    assert_predicate flash[:alert], :present?
    assert_predicate @channel.reload, :discarded?
  end
end
