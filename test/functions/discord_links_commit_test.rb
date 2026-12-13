# frozen_string_literal: true

require "test_helper"

class DiscordLinksCommitTest < ActiveSupport::TestCase
  self.use_transactional_tests = false

  OLD_URL = "https://discord.com/api/webhooks/13201/oldtoken"
  NEW_URL = "https://discord.com/api/webhooks/13202/newtoken"
  THIRD_URL = "https://discord.com/api/webhooks/13203/thirdtoken"

  setup do
    @channel = DiscordChannel.create!(remote_id: "G1320", name: "서버", channel_id: "COLD",
                                      channel_name: "old", webhook_url: OLD_URL)
  end

  teardown do
    DiscordChannel.where(remote_id: "G1320").delete_all
  end

  def link(url: NEW_URL, channel_id: "CNEW")
    oauth = { guild: { id: "G1320", name: "서버" }, webhook: { url:, channel_id:, name: "news" } }
    DiscordLinks.link!(oauth, client_id: "dc-123")
  end

  def capture_deletes
    deleted = []
    DiscordClient.stub(:verify_oauth_target!, nil) do
      DiscordClient.stub(:delete_webhook, ->(url) { deleted << url; nil }) do
        yield deleted
      end
    end
    deleted
  end

  test "채널 교체는 최상위 커밋 이후 이전 webhook만 정리한다" do
    @channel.allow_channel_change!
    deleted = capture_deletes do |calls|
      NotificationChannel.transaction do
        link
        assert_empty calls
        assert_equal NEW_URL, @channel.reload.webhook_url
      end
    end

    assert_equal [ OLD_URL ], deleted
    assert_equal NEW_URL, @channel.reload.webhook_url
    assert_not @channel.channel_change_allowed?
  end

  test "외부 트랜잭션 롤백은 이전 webhook과 교체 허용을 보존한다" do
    @channel.allow_channel_change!
    deleted = capture_deletes do
      NotificationChannel.transaction do
        link
        raise ActiveRecord::Rollback
      end
    end

    assert_empty deleted
    assert_equal OLD_URL, @channel.reload.webhook_url
    assert_equal "COLD", @channel.channel_id
    assert_predicate @channel, :channel_change_allowed?
  end

  test "같은 채널의 연속 재연동은 직전 webhook만 정리한다" do
    @channel.allow_channel_change!
    deleted = capture_deletes do
      link(channel_id: "COLD")
      link(url: THIRD_URL, channel_id: "COLD")
      link(url: THIRD_URL, channel_id: "COLD")
    end

    assert_equal [ OLD_URL, NEW_URL ], deleted
    assert_equal THIRD_URL, @channel.reload.webhook_url
    assert_predicate @channel, :channel_change_allowed?
  end

  test "같은 트랜잭션에서 다시 사용하게 된 webhook은 보호한다" do
    deleted = capture_deletes do
      NotificationChannel.transaction do
        link(channel_id: "COLD")
        link(url: OLD_URL, channel_id: "COLD")
      end
    end

    assert_equal [ NEW_URL ], deleted
    assert_equal OLD_URL, @channel.reload.webhook_url
  end

  test "정리 실패는 커밋된 연동을 되돌리지 않는다" do
    @channel.allow_channel_change!
    DiscordClient.stub(:verify_oauth_target!, nil) do
      DiscordClient.stub(:delete_webhook, ->(*) { raise DiscordClient::ApiError, "oldtoken" }) do
        link
      end
    end

    assert_equal NEW_URL, @channel.reload.webhook_url
    assert_not @channel.channel_change_allowed?
  end
end
