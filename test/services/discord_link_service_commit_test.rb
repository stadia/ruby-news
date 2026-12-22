# frozen_string_literal: true

require "test_helper"

class DiscordLinkServiceCommitTest < ActiveSupport::TestCase
  # 정리는 최상위 트랜잭션 커밋 뒤(after_all_transactions_commit)에 돈다. 테스트 트랜잭션으로 감싸면
  # 커밋이 일어나지 않아 이 파일만 끄고, 만든 행은 teardown에서 지운다.
  self.use_transactional_tests = false

  OLD_URL = "https://discord.com/api/webhooks/13201/oldtoken"
  NEW_URL = "https://discord.com/api/webhooks/13202/newtoken"
  THIRD_URL = "https://discord.com/api/webhooks/13203/thirdtoken"

  setup do
    @channel = DiscordChannel.create!(remote_id: "G1320", name: "서버", channel_id: "COLD",
                                      channel_name: "old", webhook_url: OLD_URL)
  end

  teardown do
    DiscordChannel.where(remote_id: %w[G1320 G1320NEW]).delete_all
  end

  def link(url: NEW_URL, channel_id: "CNEW")
    oauth = { guild: { id: "G1320", name: "서버" }, webhook: { url:, channel_id:, name: "news" } }
    result = DiscordLinkService.new.call(oauth, client_id: "dc-123")

    assert_predicate result, :success?
    result.value!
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

  test "정리 실패는 커밋된 연동을 되돌리지 않고 토큰 없이 로그만 남긴다" do
    @channel.allow_channel_change!
    attempted = []
    warnings = []
    failing = lambda do |url|
      attempted << url
      raise DiscordClient::ApiError, "failed #{url}"
    end
    DiscordClient.stub(:verify_oauth_target!, nil) do
      DiscordClient.stub(:delete_webhook, failing) do
        Rails.logger.stub(:warn, ->(message = nil, *) { warnings << message.to_s }) do
          link
        end
      end
    end

    assert_equal [ OLD_URL ], attempted
    assert(warnings.any? { it.include?("id=13201") && it.include?("guild=G1320") })
    assert(warnings.none? { it.include?("oldtoken") })
    assert_equal NEW_URL, @channel.reload.webhook_url
    assert_not @channel.channel_change_allowed?
  end

  test "최초 연동은 커밋 뒤에도 webhook을 지우지 않는다" do
    oauth = { guild: { id: "G1320NEW", name: "새 서버" }, webhook: { url: THIRD_URL, channel_id: "CNEW", name: "news" } }
    deleted = capture_deletes do
      result = DiscordLinkService.new.call(oauth, client_id: "dc-123")

      assert_predicate result, :success?
    end

    assert_empty deleted
    assert_equal THIRD_URL, DiscordChannel.find_by!(remote_id: "G1320NEW").webhook_url
  end
end
