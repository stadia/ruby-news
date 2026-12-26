# frozen_string_literal: true

require "test_helper"

class PageLinksClientTest < ActiveSupport::TestCase
  MockResponse = Struct.new(:status, :body)

  test "2xx 응답의 HTML에서 비어 있지 않은 a[href] 문자열만 추출한다" do
    html = <<~HTML
      <html>
        <body>
          <a href="https://example.com/a">A</a>
          <a href="">Empty</a>
          <a href="   ">Blank</a>
          <a>No href</a>
          <a href="/relative/path">Relative</a>
        </body>
      </html>
    HTML

    [ 200, 201, 299 ].each do |status|
      Faraday.stub(:get, stub_faraday_get(status:, body: html)) do
        assert_equal [ "https://example.com/a", "/relative/path" ], PageLinksClient.fetch("https://example.com/list"), "HTTP #{status}"
      end
    end
  end

  test "공용 HttpTimeouts 값을 Faraday 요청 옵션에 설정한다" do
    requested_url = nil
    captured_options = nil
    faraday_get = lambda do |url, &block|
      request = Struct.new(:options).new(Struct.new(:open_timeout, :timeout).new)
      block.call(request)
      requested_url = url
      captured_options = request.options
      MockResponse.new(200, "<html><body></body></html>")
    end

    Faraday.stub(:get, faraday_get) do
      PageLinksClient.fetch("https://example.com/list")
    end

    assert_equal "https://example.com/list", requested_url
    assert_equal HttpTimeouts::OPEN, captured_options.open_timeout
    assert_equal HttpTimeouts::REQUEST, captured_options.timeout
  end

  test "2xx 이외 응답은 빈 배열을 반환한다" do
    [ 301, 404, 500 ].each do |status|
      Faraday.stub(:get, stub_faraday_get(status:, body: '<a href="https://example.com/a">A</a>')) do
        assert_equal [], PageLinksClient.fetch("https://example.com/list")
      end
    end
  end

  test "네트워크 예외는 삼키지 않고 호출자에게 전파한다" do
    Faraday.stub(:get, ->(*) { raise Faraday::ConnectionFailed, "timeout" }) do
      assert_raises(Faraday::ConnectionFailed) do
        PageLinksClient.fetch("https://example.com/list")
      end
    end
  end

  private

  def stub_faraday_get(status:, body:)
    lambda do |_url, &block|
      block.call(Struct.new(:options).new(Struct.new(:open_timeout, :timeout).new))
      MockResponse.new(status, body)
    end
  end
end
