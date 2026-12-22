# frozen_string_literal: true

require "test_helper"

class DiscordLinkServiceTest < ActiveSupport::TestCase
  NEW_URL = "https://discord.com/api/webhooks/124/newtoken"

  def oauth(url: NEW_URL)
    { guild: { id: "GNEW", name: "새 서버" }, webhook: { url:, channel_id: "CNEW", name: "news" } }
  end

  def capture_deletes(&)
    deleted = []
    DiscordClient.stub(:delete_webhook, ->(url) { deleted << url; nil }, &)
    deleted
  end

  # 공급자 검증 실패로 연동을 끝내 새 webhook 정리 경로를 태운다. 삭제를 요청한 URL을 돌려준다.
  def failed_link_deletes(url: NEW_URL)
    capture_deletes { fail_link(url:) }
  end

  def fail_link(url: NEW_URL)
    failing = ->(*, **) { raise DiscordClient::ApiError, "mismatch" }
    DiscordClient.stub(:verify_oauth_target!, failing) { DiscordLinkService.new.call(oauth(url:), client_id: "dc-123") }
  end

  # 정리 요청이 실패할 때 남는 warn 로그를 모은다. 연동은 원래 사유의 Failure로 끝나야 한다.
  def failed_cleanup_warnings(delete_webhook)
    warnings = []
    result = nil
    DiscordClient.stub(:delete_webhook, delete_webhook) do
      Rails.logger.stub(:warn, ->(message = nil, *) { warnings << message.to_s }) { result = fail_link }
    end

    assert_equal :callback_failed, result.failure.first
    warnings
  end

  test "서비스는 OperationService를 상속한다" do
    assert_kind_of OperationService, DiscordLinkService.new
  end

  test "검증을 통과하면 guild 채널을 저장해 Success로 돌려준다" do
    result = nil
    deleted = DiscordClient.stub(:verify_oauth_target!, nil) do
      capture_deletes { result = DiscordLinkService.new.call(oauth, client_id: "dc-123") }
    end

    assert_empty deleted
    assert_predicate result, :success?
    channel = result.value!

    assert_kind_of DiscordChannel, channel
    assert_equal [ "GNEW", "CNEW", NEW_URL ], [ channel.remote_id, channel.channel_id, channel.webhook_url ]
    assert_predicate channel, :persisted?
  end

  test "이름 없는 webhook은 unknown 채널명으로 저장한다" do
    response = oauth
    response[:webhook][:name] = ""

    result = DiscordClient.stub(:verify_oauth_target!, nil) { DiscordLinkService.new.call(response, client_id: "dc-123") }

    assert_predicate result, :success?
    assert_equal "unknown", result.value!.channel_name
  end

  test "검증에 실패하면 새 webhook을 정리하고 callback_failed Failure를 반환한다" do
    failing = ->(*, **) { raise DiscordClient::ApiError, "mismatch" }
    result = nil

    deleted = DiscordClient.stub(:verify_oauth_target!, failing) do
      capture_deletes { result = DiscordLinkService.new.call(oauth, client_id: "dc-123") }
    end

    assert_equal [ NEW_URL ], deleted
    assert_predicate result, :failure?
    reason, error = result.failure

    assert_equal :callback_failed, reason
    assert_kind_of DiscordClient::ApiError, error
    refute DiscordChannel.exists?(remote_id: "GNEW")
  end

  test "guild나 webhook이 없으면 새 webhook을 정리하고 missing_target Failure를 반환한다" do
    response = oauth.except(:guild)
    result = nil

    deleted = DiscordClient.stub(:verify_oauth_target!, ->(*, **) { flunk "대상이 없으면 검증하지 않는다" }) do
      capture_deletes { result = DiscordLinkService.new.call(response, client_id: "dc-123") }
    end

    assert_equal [ NEW_URL ], deleted
    assert_predicate result, :failure?
    assert_equal :missing_target, result.failure
  end

  {
    "webhook이 없는" => { guild: { id: "GNEW", name: "새 서버" } },
    "webhook이 빈" => { guild: { id: "GNEW", name: "새 서버" }, webhook: {} },
    "내용이 없는" => {}
  }.each do |name, response|
    test "#{name} OAuth 응답은 정리 요청 없이 missing_target Failure를 반환한다" do
      result = nil

      deleted = DiscordClient.stub(:verify_oauth_target!, ->(*, **) { flunk "대상이 없으면 검증하지 않는다" }) do
        capture_deletes { result = DiscordLinkService.new.call(response, client_id: "dc-123") }
      end

      assert_empty deleted
      assert_equal :missing_target, result.failure
    end
  end

  test "다른 채널로의 재연동이 거부되면 새 webhook을 정리하고 relink_rejected Failure를 반환한다" do
    existing = DiscordChannel.create!(remote_id: "GNEW", name: "서버", channel_id: "COLD", channel_name: "old",
                                      webhook_url: "https://discord.com/api/webhooks/1/oldtoken")
    result = nil

    deleted = DiscordClient.stub(:verify_oauth_target!, nil) do
      capture_deletes { result = DiscordLinkService.new.call(oauth, client_id: "dc-123") }
    end

    assert_equal [ NEW_URL ], deleted
    assert_predicate result, :failure?
    reason, error = result.failure

    assert_equal :relink_rejected, reason
    assert_kind_of NotificationChannel::RelinkRejected, error
    assert_equal "COLD", existing.reload.channel_id
  end

  test "DB 저장 중 ActiveRecord 오류가 나면 새 webhook을 정리하고 callback_failed Failure를 반환한다" do
    result = nil
    link_args = nil
    failing_link = lambda do |channel, **attributes|
      link_args = [ channel.remote_id, attributes ]
      raise ActiveRecord::RecordNotUnique, "duplicate"
    end

    deleted = DiscordClient.stub(:verify_oauth_target!, nil) do
      NotificationChannelLinks.stub(:link!, failing_link) do
        capture_deletes { result = DiscordLinkService.new.call(oauth, client_id: "dc-123") }
      end
    end

    assert_equal [ NEW_URL ], deleted
    assert_predicate result, :failure?
    reason, error = result.failure

    assert_equal :callback_failed, reason
    assert_kind_of ActiveRecord::RecordNotUnique, error
    assert_equal [ "GNEW", { channel_id: "CNEW", name: "새 서버", webhook_url: NEW_URL, channel_name: "news" } ], link_args
  end

  test "webhook URL이 없거나 이미 저장된 webhook이면 정리하지 않는다" do
    warnings = []
    deleted = nil
    Rails.logger.stub(:warn, ->(message = nil, *) { warnings << message.to_s }) do
      deleted = failed_link_deletes(url: nil)
    end

    assert_empty deleted
    assert(warnings.none? { it.include?("Skipped Discord webhook cleanup") })

    notification_channels(:acme_discord).update!(webhook_url: NEW_URL)

    assert_empty failed_link_deletes
  end

  test "정리에 실패해도 예외를 던지지 않고 토큰 없이 로그를 남긴다" do
    warnings = failed_cleanup_warnings(->(url) { raise DiscordClient::ApiError, "failed #{url} token=newtoken" })

    assert(warnings.any? { it.include?("id=124") && it.include?("DiscordClient::ApiError") })
    assert(warnings.none? { it.include?("newtoken") })
  end

  test "정리 실패 로그에 guild를 남긴다" do
    warnings = failed_cleanup_warnings(->(_url) { raise DiscordClient::ApiError, "boom" })

    assert(warnings.any? { it.include?("Failed to cleanup") && it.include?("guild=GNEW") })
  end

  test "guild가 없는 응답에서 정리 실패가 나도 2차 예외 없이 로그를 남긴다" do
    warnings = []
    result = nil
    DiscordClient.stub(:delete_webhook, ->(_url) { raise DiscordClient::ApiError, "boom" }) do
      Rails.logger.stub(:warn, ->(message = nil, *) { warnings << message.to_s }) do
        result = DiscordLinkService.new.call(oauth.except(:guild), client_id: "dc-123")
      end
    end

    assert_equal :missing_target, result.failure
    assert(warnings.any? { it.include?("Failed to cleanup Discord webhook id=124 guild=:") })
  end

  test "API 버전이 다른 같은 webhook과 폐기된 채널을 보호한다" do
    channel = notification_channels(:acme_discord)
    channel.update!(webhook_url: NEW_URL)
    channel.discard!

    assert_empty failed_link_deletes(url: NEW_URL.sub("/api/", "/api/v10/"))
  end

  test "/api/v10/로 저장된 webhook은 /api/ 형식 정리 요청에서도 보호한다" do
    notification_channels(:acme_discord).update!(webhook_url: NEW_URL.sub("/api/", "/api/v10/"))

    assert_empty failed_link_deletes
  end

  test "webhook id가 접두사만 같은 다른 webhook은 보호 대상이 아니다" do
    notification_channels(:acme_discord).update!(webhook_url: "https://discord.com/api/webhooks/1240/othertoken")

    assert_equal [ NEW_URL ], failed_link_deletes
  end

  test "정리 실패 로그에 토큰 없는 실패 사유를 남긴다" do
    warnings = failed_cleanup_warnings(->(_url) { raise DiscordClient::WebhookDeleteFailed, "HTTP 429" })

    assert(warnings.any? { it.include?("id=124") && it.include?("HTTP 429") })
  end

  test "정리 중 예기치 않은 예외도 로그만 남기고 삼킨다" do
    warnings = failed_cleanup_warnings(->(_url) { raise ArgumentError, "boom newtoken" })

    assert(warnings.any? { it.include?("id=124") && it.include?("ArgumentError") })
    assert(warnings.none? { it.include?("newtoken") })
  end

  test "Discord 형식이 아닌 webhook은 정리를 생략하고 토큰 없이 guild와 함께 로그를 남긴다" do
    warnings = []
    deleted = nil
    Rails.logger.stub(:warn, ->(message = nil, *) { warnings << message.to_s }) do
      deleted = failed_link_deletes(url: "https://example.com/api/webhooks/1/secrettoken")
    end

    assert_empty deleted
    assert(warnings.any? { it.include?("Skipped Discord webhook cleanup") && it.include?("guild=GNEW") })
    assert(warnings.none? { it.include?("secrettoken") })
  end
end
