# frozen_string_literal: true

require "test_helper"

class GoogleNewsTest < ActiveSupport::TestCase
  LINK = "https://news.google.com/rss/articles/CBMiABC?oc=5"
  PAGE = '<c-wiz><div data-n-a-id="CBMiABC" data-n-a-ts="1767000000" data-n-a-sg="SIGNATURE"></div></c-wiz>'

  test "Google News 기사 링크만 알아본다" do
    assert GoogleNews.link?(LINK)
    assert_not GoogleNews.link?("https://example.com/rss/articles/CBMiABC")
    assert_not GoogleNews.link?("not a url")
  end

  test "중간 페이지의 서명값을 보내 원문 주소를 얻는다" do
    sent = nil
    post = ->(_url, body) { sent = body; response(resolved("https://example.com/post")) }

    with_page(PAGE) do
      Faraday.stub(:post, post) do
        assert_equal "https://example.com/post", GoogleNews.original_url(LINK)
      end
    end

    request = JSON.parse(JSON.parse(URI.decode_www_form(sent).to_h.fetch("f.req")).dig(0, 0, 1))

    assert_equal [ "CBMiABC", 1_767_000_000, "SIGNATURE" ], request.last(3)
  end

  test "중간 페이지에 서명값이 없으면 Error를 낸다" do
    with_page("<html><body>consent</body></html>") do
      assert_raises(GoogleNews::Error) { GoogleNews.original_url(LINK) }
    end
  end

  test "원문 주소 요청이 거부되면 Error를 낸다" do
    with_page(PAGE) do
      Faraday.stub(:post, ->(*) { response("<html>Sorry</html>", status: 429) }) do
        error = assert_raises(GoogleNews::Error) { GoogleNews.original_url(LINK) }

        assert_match "429", error.message
      end
    end
  end

  test "응답 모양이 바뀌었거나 http 주소가 아니면 Error를 낸다" do
    changed = [ "not json", ")]}'\n\n[]", ")]}'\n\n[[\"wrb.fr\",\"Fbv4je\",null]]", resolved(nil), resolved("javascript:alert(1)"), resolved(LINK) ]

    with_page(PAGE) do
      changed.each do |body|
        Faraday.stub(:post, ->(*) { response(body) }) do
          assert_raises(GoogleNews::Error, body) { GoogleNews.original_url(LINK) }
        end
      end
    end
  end

  test "JSON이지만 구조가 다른 응답도 Error를 낸다" do
    inner = ->(payload) { JSON.generate([ [ "wrb.fr", "Fbv4je", payload ] ]) }
    changed = [ "null", "1", "{}", "[null]", "[true]", "[[]]", inner.call(1), inner.call("null"), inner.call("true"), inner.call("{}") ]

    with_page(PAGE) do
      changed.each do |body|
        Faraday.stub(:post, ->(*) { response(body) }) do
          assert_raises(GoogleNews::Error, body) { GoogleNews.original_url(LINK) }
        end
      end
    end
  end

  test "원문 주소의 형식이 잘못됐거나 호스트가 없으면 Error를 낸다" do
    with_page(PAGE) do
      [ "https://exa mple.com/post", "https://", "https:///post", "http:post", [ "https://example.com/post" ] ].each do |url|
        Faraday.stub(:post, ->(*) { response(resolved(url)) }) do
          assert_raises(GoogleNews::Error, url.inspect) { GoogleNews.original_url(LINK) }
        end
      end
    end
  end

  test "통신 예외와 차단된 주소도 Error로 알린다" do
    [ Faraday::TimeoutError.new("timeout"), SafeHttp::BlockedUrlError.new("blocked") ].each do |failure|
      SafeHttp.stub(:get_following_redirects, ->(_link) { raise failure }) do
        assert_raises(GoogleNews::Error) { GoogleNews.original_url(LINK) }
      end
    end
  end

  private

  def with_page(body, status: 200, &)
    fetched = SafeHttp::Fetched.new(response: response(body, status:), url: LINK)
    SafeHttp.stub(:get_following_redirects, fetched, &)
  end

  def response(body, status: 200)
    Faraday::Response.new(status:, body:, response_headers: {})
  end

  # 2026-12-30에 받은 실제 응답의 모양이다.
  def resolved(url)
    ")]}'\n\n" + JSON.generate([ [ "wrb.fr", "Fbv4je", JSON.generate([ "garturlres", url, 1 ]), nil, nil, nil, "generic" ], [ "di", 11 ] ])
  end
end
