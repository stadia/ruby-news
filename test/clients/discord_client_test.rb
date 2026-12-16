# frozen_string_literal: true

require "test_helper"

class DiscordClientTest < ActiveSupport::TestCase
  test "post_embed는 Discord webhook으로 embed를 전송하고 message id를 반환한다" do
    channel = notification_channels(:acme_discord)
    client = DiscordClient.new(channel)

    response_body = { "id" => "msg-123", "content" => "" }.to_json
    fake_response = Struct.new(:body).new(response_body)

    fake_webhook = Struct.new(:response) do
      def execute(_builder, _wait, &block)
        response
      end
    end.new(fake_response)

    Discordrb::Webhooks::Client.stub(:new, fake_webhook) do
      result = client.post_embed(title: "Test", url: "https://example.com", description: "desc", color: 3447003)

      assert_equal "msg-123", result
    end
  end

  test "post_embed는 RestClient 오류를 ApiError로 래핑한다" do
    channel = notification_channels(:acme_discord)
    client = DiscordClient.new(channel)

    fake_webhook = Struct.new(:exception) do
      def execute(*, &)
        raise exception
      end
    end.new(RestClient::Forbidden.new)

    error = assert_raises(DiscordClient::ApiError) do
      Discordrb::Webhooks::Client.stub(:new, fake_webhook) do
        client.post_embed(title: "Test", url: "https://example.com")
      end
    end

    assert_includes error.message, "RestClient::Forbidden"
  end

  test "authorize_url은 Discord OAuth URL을 생성한다" do
    url = DiscordClient.authorize_url(client_id: "dc-123", redirect_uri: "https://example.com/callback", state: "abc")

    assert_includes url, "discord.com/api/oauth2/authorize"
    assert_includes url, "client_id=dc-123"
    assert_includes url, "state=abc"
    assert_includes url, "scope=bot+webhook.incoming"
  end

  test "exchange_code는 Faraday 오류를 ApiError로 래핑한다" do
    faraday_error = Faraday::ConnectionFailed.new("connection refused")

    Faraday.stub(:post, ->(*) { raise faraday_error }) do
      error = assert_raises(DiscordClient::ApiError) do
        DiscordClient.exchange_code("bad-code", client_id: "dc-123", client_secret: "secret", redirect_uri: "https://example.com/callback")
      end

      assert_includes error.message, "connection refused"
    end
  end

  test "authorize_url은 빈 client_id로 승인 URL을 만들지 않는다" do
    [ nil, "", " \t" ].each do |client_id|
      assert_raises(DiscordClient::ApiError) do
        DiscordClient.authorize_url(client_id:, redirect_uri: "https://example.com/callback", state: "abc")
      end
    end
  end

  test "exchange_code는 빈 자격증명을 HTTP 요청 전에 거부한다" do
    [ nil, "", " \t" ].each do |blank_value|
      [ { client_id: blank_value, client_secret: "secret" },
        { client_id: "dc-123", client_secret: blank_value } ].each do |credentials|
        Faraday.stub(:post, ->(*) { flunk "빈 자격증명을 전송했습니다" }) do
          assert_raises(DiscordClient::ApiError) do
            DiscordClient.exchange_code("code", **credentials, redirect_uri: "https://example.com/callback")
          end
        end
      end
    end
  end

  test "exchange_code는 전달받은 OAuth 폼과 요청 timeout을 설정한다" do
    timeout_values = []
    request_params = nil
    response = Struct.new(:success?, :status, :body).new(true, 200, { "guild" => { "id" => "G1" } }.to_json)

    request_factory = lambda do
      options = Struct.new(:open_timeout, :timeout).new
      Struct.new(:headers, :body, :options).new({}, nil, options)
    end

    Faraday.stub(:post, lambda { |url, &block|
      req = request_factory.call
      block.call(req)
      timeout_values << [ url, req.options.open_timeout, req.options.timeout ]
      request_params = URI.decode_www_form(req.body).to_h
      response
    }) do
      DiscordClient.exchange_code("good-code", client_id: "dc-123", client_secret: "secret", redirect_uri: "https://example.com/callback")
    end

    assert_equal "dc-123", request_params.fetch("client_id")
    assert_equal "secret", request_params.fetch("client_secret")
    assert_equal "good-code", request_params.fetch("code")
    assert_equal "https://example.com/callback", request_params.fetch("redirect_uri")
    assert_equal "authorization_code", request_params.fetch("grant_type")

    assert_equal [
      [ DiscordClient::TOKEN_URL, 5, 10 ]
    ], timeout_values
  end
  test "OAuth verification accepts the actual webhook target and applies timeouts" do
    Faraday.stub(:get, lambda { |url, &block|
      assert_equal "https://discord.com/api/v10/webhooks/123/token", url
      request = Struct.new(:options).new(Struct.new(:open_timeout, :timeout).new)
      block.call(request)

      assert_equal 5, request.options.open_timeout
      assert_equal 10, request.options.timeout
      webhook_response(verified_webhook)
    }) { DiscordClient.verify_oauth_target!(approved_oauth, client_id: "12345") }
  end

  test "OAuth verification rejects mismatched guild channel application and webhook identity" do
    { "guild_id" => "other", "channel_id" => "other", "application_id" => "other", "id" => "other", "type" => 2 }.each do |key, value|
      response = webhook_response(verified_webhook.merge(key => value))

      with_webhook_response(response) do
        assert_raises(DiscordClient::ApiError) { DiscordClient.verify_oauth_target!(approved_oauth, client_id: "12345") }
      end
    end
  end

  test "OAuth verification rejects unsafe URLs without sending any requests" do
    [ "http://discord.com/api/webhooks/123/token", "https://discord.com.attacker.test/api/webhooks/123/token",
      "https://discord.com/api/webhooks/123/token?wait=true", "https://user@discord.com/api/webhooks/123/token" ].each do |url|
      oauth = approved_oauth
      oauth[:webhook][:url] = url

      Faraday.stub(:get, ->(*) { flunk "Invalid webhook must not trigger a request" }) do
        assert_raises(DiscordClient::ApiError) { DiscordClient.verify_oauth_target!(oauth, client_id: "12345") }
      end
    end
  end

  test "OAuth verification rejects disagreement between the approved guild and webhook guild" do
    oauth = approved_oauth
    oauth[:webhook][:guild_id] = "other"

    Faraday.stub(:get, ->(*) { flunk "Mismatched guild must not trigger a request" }) do
      assert_raises(DiscordClient::ApiError) { DiscordClient.verify_oauth_target!(oauth, client_id: "12345") }
    end
  end

  test "OAuth verification rejects unsuccessful or malformed provider responses" do
    responses = [ Struct.new(:success?, :status, :body).new(false, 404, ""),
                  Struct.new(:success?, :status, :body).new(true, 200, "not JSON"), webhook_response([]) ]
    responses.each do |response|
      with_webhook_response(response) do
        assert_raises(DiscordClient::ApiError) { DiscordClient.verify_oauth_target!(approved_oauth, client_id: "12345") }
      end
    end
  end

  test "OAuth verification refuses to trust a webhook when client_id is not configured" do
    response = webhook_response(verified_webhook.except("application_id"))

    with_webhook_response(response) do
      error = assert_raises(DiscordClient::ApiError) { DiscordClient.verify_oauth_target!(approved_oauth, client_id: nil) }

      assert_includes error.message, "client_id"
    end
  end

  test "OAuth verification compares application_id as a string" do
    with_webhook_response(webhook_response(verified_webhook)) do
      assert_nil DiscordClient.verify_oauth_target!(approved_oauth, client_id: "12345")
    end
  end

  test "OAuth verification names the mismatched fields" do
    response = webhook_response(verified_webhook.merge("channel_id" => "other", "type" => 2))

    with_webhook_response(response) do
      error = assert_raises(DiscordClient::ApiError) { DiscordClient.verify_oauth_target!(approved_oauth, client_id: "12345") }

      assert_includes error.message, "channel_id"
      assert_includes error.message, "type"
      refute_includes error.message, "guild_id"
    end
  end

  test "OAuth verification reports the HTTP status of a failed lookup" do
    with_webhook_response(Struct.new(:success?, :status, :body).new(false, 429, "")) do
      error = assert_raises(DiscordClient::ApiError) { DiscordClient.verify_oauth_target!(approved_oauth, client_id: "12345") }

      assert_includes error.message, "429"
    end
  end

  test "OAuth verification wraps network errors without leaking the webhook token" do
    Faraday.stub(:get, ->(*) { raise Faraday::ConnectionFailed, "Failed to open https://discord.com/api/v10/webhooks/123/token" }) do
      error = assert_raises(DiscordClient::ApiError) { DiscordClient.verify_oauth_target!(approved_oauth, client_id: "12345") }

      assert_includes error.message, "Faraday::ConnectionFailed"
      refute_includes error.message, "/123/token"
    end
  end

  test "provider_webhook_url? accepts only Discord webhook URLs" do
    assert DiscordClient.provider_webhook_url?("https://discord.com/api/webhooks/123/token")
    assert DiscordClient.provider_webhook_url?("https://discord.com/api/v10/webhooks/123/token")
    assert_not DiscordClient.provider_webhook_url?("https://discord.com.attacker.test/api/webhooks/123/token")
    assert_not DiscordClient.provider_webhook_url?("https://discord.com/api/webhooks/123/token?wait=true")
    assert_not DiscordClient.provider_webhook_url?(nil)
  end

  test "delete_webhook 실패는 토큰 없는 사유(HTTP 상태·네트워크 예외 클래스)를 담는다" do
    url = "https://discord.com/api/webhooks/123/secrettoken"
    response = Struct.new(:success?, :status).new(false, 404)
    http = Faraday.stub(:delete, ->(*) { response }) do
      assert_raises(DiscordClient::WebhookDeleteFailed) { DiscordClient.delete_webhook(url) }
    end
    network = Faraday.stub(:delete, ->(*) { raise Faraday::ConnectionFailed, "failed #{url}" }) do
      assert_raises(DiscordClient::WebhookDeleteFailed) { DiscordClient.delete_webhook(url) }
    end

    assert_equal "HTTP 404", http.reason
    assert_equal "Faraday::ConnectionFailed", network.reason
    assert_kind_of DiscordClient::ApiError, network
    [ http, network ].each { |error| refute_includes error.message, "secrettoken" }
  end

  test "webhook_id는 Discord webhook URL에서만 id를 꺼낸다" do
    assert_equal "123", DiscordClient.webhook_id("https://discord.com/api/webhooks/123/token")
    assert_equal "123", DiscordClient.webhook_id("https://discord.com/api/v10/webhooks/123/token")
    assert_nil DiscordClient.webhook_id("https://example.com/api/webhooks/123/token")
    assert_nil DiscordClient.webhook_id(nil)
  end

  # 허용 접두사와 정규식이 같은 출처라 저장 URL 조회 패턴도 모두 맞는다.
  test "webhook_url_like_patterns는 허용한 모든 형식을 덮는다" do
    patterns = DiscordClient.webhook_url_like_patterns("123")

    assert_equal DiscordClient::WEBHOOK_URL_PREFIXES.size, patterns.size
    DiscordClient::WEBHOOK_URL_PREFIXES.each do |prefix|
      assert_includes patterns, "#{prefix}123/%"
      assert DiscordClient.provider_webhook_url?("#{prefix}123/token")
    end
  end

  test "exchange_code rejects JSON responses without an OAuth object" do
    response = Struct.new(:success?, :status, :body).new(true, 200, "[]")

    Faraday.stub(:post, ->(*) { response }) do
      assert_raises(DiscordClient::ApiError) do
        DiscordClient.exchange_code("code", client_id: "dc-123", client_secret: "secret", redirect_uri: "https://example.com/callback")
      end
    end
  end

  private

  def approved_oauth
    { guild: { id: "G123" }, webhook: { guild_id: "G123", channel_id: "C123", url: "https://discord.com/api/webhooks/123/token" } }.with_indifferent_access
  end

  def verified_webhook
    { "id" => "123", "type" => 1, "guild_id" => "G123", "channel_id" => "C123", "application_id" => "12345" }
  end

  def webhook_response(body)
    Struct.new(:success?, :status, :body).new(true, 200, body.to_json)
  end

  def with_webhook_response(response)
    Faraday.stub(:get, ->(_url, &block) {
      request = Struct.new(:options).new(Struct.new(:open_timeout, :timeout).new)
      block.call(request)
      response
    }) { yield }
  end
end
