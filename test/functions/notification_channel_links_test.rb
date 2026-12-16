# frozen_string_literal: true

require "test_helper"

class NotificationChannelLinksTest < ActiveSupport::TestCase
  test "새 채널은 받은 값과 확인 시각으로 저장한다" do
    channel = SlackChannel.new(remote_id: "TNEW")

    freeze_time do
      NotificationChannelLinks.link!(channel, channel_id: "CNEW", name: "새 팀",
                                              webhook_url: "https://hooks.slack.com/services/A/B/C", channel_name: "news")

      channel.reload

      assert_equal [ "CNEW", "새 팀", "news" ], [ channel.channel_id, channel.name, channel.channel_name ]
      assert_equal Time.current, channel.last_verified_at
    end
  end

  test "같은 채널의 재연동은 웹훅을 갱신한다" do
    channel = notification_channels(:acme_slack)

    NotificationChannelLinks.link!(channel, channel_id: channel.channel_id, name: channel.name,
                                            webhook_url: "https://hooks.slack.com/services/X/Y/Z", channel_name: "news")

    assert_equal "https://hooks.slack.com/services/X/Y/Z", channel.reload.webhook_url
  end

  test "다른 채널로 옮기는 재연동은 거부하고 저장하지 않는다" do
    channel = notification_channels(:acme_slack)
    before = channel.webhook_url

    assert_raises(NotificationChannel::RelinkRejected) do
      NotificationChannelLinks.link!(channel, channel_id: "COTHER", name: channel.name,
                                              webhook_url: "https://hooks.slack.com/services/X/Y/Z", channel_name: "other")
    end
    assert_equal before, channel.reload.webhook_url
  end

  test "삭제된 채널은 같은 채널이어도 복구하지 않는다" do
    channel = notification_channels(:acme_slack)
    channel.discard!

    error = assert_raises(NotificationChannel::RelinkRejected) do
      NotificationChannelLinks.link!(channel, channel_id: channel.channel_id, name: channel.name,
                                              webhook_url: "https://hooks.slack.com/services/X/Y/Z", channel_name: "news")
    end
    assert_equal :discarded, error.reason
    assert_predicate channel.reload, :discarded?
  end

  test "관리자가 채널 교체를 허용하면 다른 채널로 한 번만 옮길 수 있다" do
    channel = notification_channels(:acme_slack)
    channel.allow_channel_change!

    NotificationChannelLinks.link!(channel, channel_id: "COTHER", name: channel.name,
                                            webhook_url: "https://hooks.slack.com/services/X/Y/Z", channel_name: "other")

    assert_equal "COTHER", channel.reload.channel_id
    assert_not channel.channel_change_allowed?
    assert_raises(NotificationChannel::RelinkRejected) do
      NotificationChannelLinks.link!(channel, channel_id: "CTHIRD", name: channel.name,
                                              webhook_url: "https://hooks.slack.com/services/X/Y/W", channel_name: "third")
    end
  end

  test "같은 채널로 재연동하면 채널 교체 허용 플래그를 소진하지 않는다" do
    channel = notification_channels(:acme_slack)
    channel.allow_channel_change!

    NotificationChannelLinks.link!(channel, channel_id: channel.channel_id, name: channel.name,
                                            webhook_url: "https://hooks.slack.com/services/X/Y/Z", channel_name: "news")

    assert_predicate channel.reload, :channel_change_allowed?
  end

  test "거절된 재연동은 채널 교체 허용 플래그를 소진하지 않는다" do
    channel = notification_channels(:acme_slack)
    channel.allow_channel_change!
    channel.discard!

    assert_raises(NotificationChannel::RelinkRejected) do
      NotificationChannelLinks.link!(channel, channel_id: "COTHER", name: channel.name,
                                              webhook_url: "https://hooks.slack.com/services/X/Y/Z", channel_name: "other")
    end

    assert_predicate channel.reload, :channel_change_allowed?
  end

  test "재연동은 행 잠금 이후 직전 webhook을 전달한다" do
    channel = notification_channels(:acme_discord)
    stale = DiscordChannel.find(channel.id)
    first_url = "https://discord.com/api/webhooks/13202/first"
    second_url = "https://discord.com/api/webhooks/13203/second"

    NotificationChannelLinks.link!(channel, channel_id: channel.channel_id, name: channel.name,
                                            webhook_url: first_url, channel_name: channel.channel_name)
    previous = []
    NotificationChannelLinks.link!(stale, channel_id: channel.channel_id, name: channel.name,
                                          webhook_url: second_url, channel_name: channel.channel_name) do |url|
      previous << url
    end

    assert_equal [ first_url ], previous
    assert_equal second_url, channel.reload.webhook_url
  end

  def yielded_urls(channel, **attrs)
    urls = []
    NotificationChannelLinks.link!(channel, **attrs) { |url| urls << url }
    urls
  end

  test "블록은 저장된 직전 webhook이 바뀔 때만 받는다" do
    channel = notification_channels(:acme_discord)
    attrs = { channel_id: channel.channel_id, name: channel.name, channel_name: channel.channel_name }

    assert_empty yielded_urls(channel, **attrs, webhook_url: channel.webhook_url), "같은 URL"

    unsaved = DiscordChannel.new(remote_id: "GUNSAVED", webhook_url: "https://discord.com/api/webhooks/1/unsaved")

    assert_empty yielded_urls(unsaved, channel_id: "C1", name: "새 서버", channel_name: "news",
                                       webhook_url: "https://discord.com/api/webhooks/2/saved"), "저장된 적 없는 레코드"
  end

  test "재연동이 거부되면 블록을 부르지 않는다" do
    channel = notification_channels(:acme_discord)
    urls = []

    assert_raises(NotificationChannel::RelinkRejected) do
      NotificationChannelLinks.link!(channel, channel_id: "COTHER", name: channel.name, channel_name: "other",
                                              webhook_url: "https://discord.com/api/webhooks/9/other") { |url| urls << url }
    end

    assert_empty urls
  end
end
