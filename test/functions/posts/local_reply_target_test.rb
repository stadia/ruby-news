# frozen_string_literal: true

require "test_helper"

# 인박스가 받은 inReplyTo URL이 이 서버의 글·기사를 가리키는지 가리고, 가리키면 그 레코드를 찾는다.
# 호출부(Posts::FederationIngest) 통합 동작은 test/models/concerns/posts/federation_ingest_test.rb가 맡는다.
class Posts::LocalReplyTargetTest < ActiveSupport::TestCase
  setup do
    @host = Rails.application.routes.default_url_options[:host] || "www.example.com"
  end

  test "local_url? matches Hosts.local_host? and the routing host exactly ignoring case" do
    assert Posts::LocalReplyTarget.local_url?("https://ruby-news.dev/posts/1")
    assert Posts::LocalReplyTarget.local_url?("https://#{@host.upcase}/posts/1")
    assert_not Posts::LocalReplyTarget.local_url?("https://#{@host}.attacker.example/posts/1")
    assert_not Posts::LocalReplyTarget.local_url?("/posts/1")
  end

  test "local_url? logs and rejects an unparseable URL" do
    output = StringIO.new

    Rails.stub(:logger, ActiveSupport::Logger.new(output)) do
      assert_not Posts::LocalReplyTarget.local_url?("https://exa mple.com/posts/1")
    end

    assert_includes output.string, "local_reply_target?: unparseable inReplyTo"
  end

  test "find resolves published, slug and blog routes" do
    post = posts(:root_post)
    post.update!(slug: "root-post-slug")
    article = articles(:ruby_article)
    blog = posts(:blog_published)

    assert_equal post, Posts::LocalReplyTarget.find("https://#{@host}/federation/published/posts/#{post.id}")
    assert_equal post, Posts::LocalReplyTarget.find("https://#{@host}/posts/#{post.slug}")
    assert_equal post, Posts::LocalReplyTarget.find("https://#{@host}/posts/#{post.id}.html")
    assert_equal article, Posts::LocalReplyTarget.find("https://#{@host}/federation/published/articles/#{article.id}/")
    assert_equal article, Posts::LocalReplyTarget.find("https://#{@host}/articles/#{article.slug}.md")
    assert_equal blog, Posts::LocalReplyTarget.find(blog.public_url)
    assert_nil Posts::LocalReplyTarget.find("https://#{@host}/posts/#{post.id}.md")
  end

  test "find does not rescue an unparseable URL (callers gate with local_url? first)" do
    assert_raises(URI::InvalidURIError) { Posts::LocalReplyTarget.find("https://exa mple.com/posts/1") }
  end

  [ "%FF", "%00" ].each do |identifier|
    test "find treats an invalid identifier #{identifier} as missing and logs it" do
      output = StringIO.new

      Rails.stub(:logger, ActiveSupport::Logger.new(output)) do
        assert_nil Posts::LocalReplyTarget.find("https://#{@host}/posts/#{identifier}")
      end

      assert_includes output.string, "unescape_identifier: invalid UTF-8 or NUL in identifier"
      assert_includes output.string, identifier
    end
  end
end
