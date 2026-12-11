# frozen_string_literal: true

require "test_helper"

class Madmin::NotificationChannelsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @channel = notification_channels(:acme_slack)
  end

  test "관리자가 아니면 볼 수 없다" do
    sign_in_as users(:john)

    get madmin_notification_channels_path

    assert_response :forbidden
  end

  test "목록과 상세는 Slack·Discord 채널을 함께 보이고 webhook URL을 싣지 않는다" do
    sign_in_as users(:admin)

    get madmin_notification_channels_path

    assert_response :success
    assert_select "tbody a[href=?]", madmin_notification_channel_path(@channel)
    assert_select "tbody a[href=?]", madmin_notification_channel_path(notification_channels(:acme_discord))
    assert_not_includes response.body, "hooks.slack.com"
    assert_not_includes response.body, "discord.com/api/webhooks"

    get madmin_notification_channel_path(@channel)

    assert_response :success
    assert_not_includes response.body, "hooks.slack.com"
  end

  test "수정 폼은 status만 바꾼다" do
    sign_in_as users(:admin)

    patch madmin_notification_channel_path(@channel),
          params: { notification_channel: { status: "inactive", channel_id: "CHACKED", webhook_url: "https://evil.example/x" } }

    @channel.reload

    assert_equal "inactive", @channel.status
    assert_equal "CNEWS1", @channel.channel_id
    assert_equal "https://hooks.slack.com/services/EXAMPLE/REDACTED", @channel.webhook_url
  end

  test "폐기하고 복원한다" do
    sign_in_as users(:admin)

    put discard_madmin_notification_channel_path(@channel)

    assert_redirected_to madmin_notification_channel_path(@channel)
    assert_predicate @channel.reload, :discarded?

    put restore_madmin_notification_channel_path(@channel)

    assert_redirected_to madmin_notification_channel_path(@channel)
    assert_predicate @channel.reload, :kept?
  end

  test "채널 교체를 허용한다" do
    sign_in_as users(:admin)

    put allow_channel_change_madmin_notification_channel_path(@channel)

    assert_redirected_to madmin_notification_channel_path(@channel)
    assert_predicate @channel.reload, :channel_change_allowed?
  end

  test "발송 기록이 있는 채널은 지우지 않고 안내한다" do
    sign_in_as users(:admin)

    assert_no_difference "NotificationChannel.count" do
      delete madmin_notification_channel_path(@channel)
    end

    assert_response :see_other
    assert_predicate flash[:alert], :present?
  end

  test "발송 기록이 없는 채널은 지워서 다음 재연동이 새 레코드로 들어간다" do
    sign_in_as users(:admin)

    assert_difference "NotificationChannel.count", -1 do
      delete madmin_notification_channel_path(notification_channels(:acme_discord))
    end

    assert_redirected_to madmin_notification_channels_path
  end
end
