# frozen_string_literal: true

require "test_helper"

# Direct coverage for the extracted Posts::FederationIngest concern (inbound
# ActivityPub parsing). Reply-target resolution is also exercised in
# post_test.rb; these tests pin the currently-undocumented edge cases:
# article_id value-type inconsistency, discarded-parent resolution, hashtag
# prefix handling, and the missing-id path.
class Posts::FederationIngestTest < ActiveSupport::TestCase
  def setup
    @article = articles(:ruby_article)
    @root_post = posts(:root_post)
    @comment_post = posts(:comment_post) # post_type :comment, belongs to ruby_article
    @local_host = Rails.application.routes.default_url_options[:host] || "www.example.com"
  end

  # ── article_id / parent_id value type ───────────────────────────────
  #
  # Every branch normalizes the id to Integer, so the regex-capture branches
  # agree with the DB-column branches (issue #871, item 1).

  test "article_id from a local /articles/ URL is an Integer" do
    hash = { "id" => "https://remote.example.com/notes/a", "content" => "댓글",
             "inReplyTo" => "https://#{@local_host}/articles/#{@article.id}" }
    result = Post.from_activitypub_object(hash)

    assert_equal @article.id, result[:article_id]
    assert_kind_of Integer, result[:article_id]
    assert_equal :comment, result[:post_type]
    assert result.key?(:parent_id)
    assert_nil result[:parent_id]
  end

  test "article_id from a federated parent is an Integer" do
    parent = Post.create!(body: "미러링된 리모트 기사", fedipub_actor: fedipub_actors(:john_actor),
                          federated_url: "https://hackers.pub/ap/notes/parent-1", article: @article)
    hash = { "id" => "https://hackers.pub/ap/notes/child-1", "content" => "답글",
             "inReplyTo" => "https://hackers.pub/ap/notes/parent-1" }
    result = Post.from_activitypub_object(hash)

    assert_equal parent.id, result[:parent_id]
    assert_equal @article.id, result[:article_id]
    assert_kind_of Integer, result[:article_id]
  end

  # ── discarded parent (verified actual behavior) ─────────────────────
  #
  # Post has no `kept` default_scope, so Post.find_by / Post.exists? DO see
  # soft-deleted rows. A reply to a discarded parent therefore resolves
  # normally rather than being orphaned. Pinned to lock in the real behavior.

  test "reply to a discarded federated parent still resolves parent_id and article_id" do
    parent = Post.create!(body: "삭제된 원격 부모", fedipub_actor: fedipub_actors(:john_actor),
                          federated_url: "https://remote.example.com/notes/discarded", article: @article)
    parent.discard!

    hash = { "id" => "https://remote.example.com/notes/reply-to-discarded", "content" => "답글",
             "inReplyTo" => "https://remote.example.com/notes/discarded" }
    result = Post.from_activitypub_object(hash)

    assert_equal parent.id, result[:parent_id]
    assert_equal @article.id, result[:article_id]
  end

  test "handle_federated_object? accepts a reply to a discarded parent's federated_url" do
    parent = Post.create!(body: "삭제된 원격 부모", fedipub_actor: fedipub_actors(:john_actor),
                          federated_url: "https://remote.example.com/notes/discarded-2")
    parent.discard!

    hash = { "id" => "https://remote.example.com/notes/reply-to-discarded",
             "type" => "Note", "inReplyTo" => "https://remote.example.com/notes/discarded-2" }

    assert Post.send(:handle_federated_object?, hash)
  end

  # ── id-less objects ─────────────────────────────────────────────────
  #
  # An object without "id" must be rejected at the inbox filter, not merely
  # logged. fedipub looks the entity up with
  # `find_by federated_url: hash['id']` (utils/object.rb), and every *local*
  # post has federated_url NULL (the gem's own `local_fedipub_entities`
  # scope is `where federated_url: nil`). So a nil id matches an arbitrary
  # local post, and an Update activity then overwrites it via
  # `assign_attributes` + `save!` (data_entity.rb).

  test "handle_federated_object? rejects an object with no id" do
    hash = { "type" => "Note", "content" => "id 없는 객체" }

    assert_not Post.send(:handle_federated_object?, hash)
  end

  test "handle_federated_object? rejects an id-less object even when it replies to a local post" do
    hash = { "type" => "Note", "content" => "id 없는 답글",
             "inReplyTo" => "https://#{@local_host}/posts/#{@root_post.id}" }

    assert_not Post.send(:handle_federated_object?, hash)
  end

  # ── local host matching is case-insensitive ─────────────────────────
  #
  # Host names are case-insensitive per DNS, and URI.parse preserves the case
  # it was given. A reply to https://RUBY-NEWS.DEV/posts/1 must resolve the
  # same as the lowercase form; otherwise it is classified remote, rejected by
  # handle_federated_object?, and the reply is silently lost.

  test "local host matching ignores case" do
    upcased = @local_host.upcase
    hash = { "id" => "https://remote.example.com/notes/upcased", "content" => "답글",
             "inReplyTo" => "https://#{upcased}/posts/#{@root_post.id}" }

    assert Post.send(:handle_federated_object?, hash)
    assert_equal @root_post.id, Post.from_activitypub_object(hash)[:parent_id]
  end

  # ── local /posts/ branch ────────────────────────────────────────────

  test "local /posts/ URL pointing at a comment fills both parent_id and article_id" do
    hash = { "id" => "https://remote.example.com/notes/b", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/posts/#{@comment_post.id}" }
    result = Post.from_activitypub_object(hash)

    assert_equal @comment_post.id, result[:parent_id]
    assert_kind_of Integer, result[:parent_id]
    assert_equal @comment_post.article_id, result[:article_id]
  end

  # A local /posts/N URL whose post no longer exists must not produce a
  # dangling parent_id — that would violate the FK on save (issue #871, item 2).
  # 없는 로컬 대상의 답글은 수신을 거부해 최상위 포스트로 남지 않는다.
  test "a missing local post is rejected instead of becoming a standalone post" do
    missing_id = Post.maximum(:id).to_i + 1_000
    hash = { "id" => "https://remote.example.com/notes/gone", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/posts/#{missing_id}" }

    # 부재 단언만으로는 호스트 분류가 깨져 원격으로 판정되는 회귀를 못 잡는다(#939).
    assert Post.send(:local_reply_target?, hash["inReplyTo"])
    assert_not Post.send(:handle_federated_object?, hash)
    assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
  end

  test "a local post public slug URL resolves to its parent" do
    @root_post.update_columns(slug: "root-slug-for-reply")
    hash = { "id" => "https://remote.example.com/notes/slug-reply", "content" => "답글",
             "inReplyTo" => @root_post.public_url }

    assert_match %r{/posts/root-slug-for-reply\z}, hash["inReplyTo"]
    assert Post.send(:handle_federated_object?, hash)
    assert_post_reply_to @root_post, Post.from_activitypub_object(hash)
  end

  test "a missing local post slug is rejected" do
    hash = { "id" => "https://remote.example.com/notes/missing-slug", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/posts/no-such-post" }

    assert_not Post.send(:handle_federated_object?, hash)
    assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
  end

  test "a local published post URL resolves to its parent" do
    hash = { "id" => "https://remote.example.com/notes/published-reply", "content" => "답글",
             "inReplyTo" => published_url("posts", @root_post.id) }

    assert Post.send(:handle_federated_object?, hash)
    assert_post_reply_to @root_post, Post.from_activitypub_object(hash)
  end

  test "a local published post URL with a trailing slash resolves to its parent" do
    hash = { "id" => "https://remote.example.com/notes/published-slash-reply", "content" => "답글",
             "inReplyTo" => "#{published_url('posts', @root_post.id)}/" }

    assert Post.send(:handle_federated_object?, hash)
    assert_post_reply_to @root_post, Post.from_activitypub_object(hash)
  end

  test "a local published article URL resolves to a comment" do
    hash = { "id" => "https://remote.example.com/notes/published-article-reply", "content" => "답글",
             "inReplyTo" => published_url("articles", @article.id) }

    assert Post.send(:handle_federated_object?, hash)
    result = Post.from_activitypub_object(hash)

    assert_equal @article.id, result[:article_id]
    assert_nil result[:parent_id]
    assert_equal :comment, result[:post_type]
  end

  test "a missing local published article is rejected" do
    hash = { "id" => "https://remote.example.com/notes/missing-published-article", "content" => "답글",
             "inReplyTo" => published_url("articles", Article.maximum(:id).to_i + 1_000) }

    assert_not Post.send(:handle_federated_object?, hash)
    assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
  end

  # 예전에 발행된 /posts/N 주소는 slug가 생긴 뒤에도 풀려야 한다.
  test "a numeric local post URL resolves a post that has a slug" do
    @root_post.update_columns(slug: "root-numeric-reply")
    hash = { "id" => "https://remote.example.com/notes/numeric-reply", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/posts/#{@root_post.id}" }

    assert Post.send(:handle_federated_object?, hash)
    assert_equal @root_post.id, Post.from_activitypub_object(hash)[:parent_id]
  end

  # ArticlesController와 같은 순서(slug → id)로 찾아야 댓글이 다른 기사에 붙지 않는다.
  test "a slug that looks like another article's id wins over the id" do
    other = articles(:korean_content_article)
    other.update_columns(slug: @article.id.to_s)
    hash = { "id" => "https://remote.example.com/notes/slug-vs-id", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/articles/#{@article.id}" }

    assert_equal other.id, Post.from_activitypub_object(hash)[:article_id]
  end

  # 디코딩 결과가 DB에 넘길 수 없는 문자열이면 PG 오류(500)가 아니라 대상 없음(404)으로 처리한다.
  [ "/posts/%FF", "/posts/%00", "/articles/%C3%28", "/articles/%00" ].each do |path|
    test "an undecodable local slug #{path} is rejected as a missing target" do
      hash = { "id" => "https://remote.example.com/notes/undecodable", "content" => "답글",
               "inReplyTo" => "https://#{@local_host}#{path}" }

      assert_not Post.send(:handle_federated_object?, hash)
      assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
    end
  end

  test "a local post URL with a trailing slash resolves to its parent" do
    @root_post.update_columns(slug: "root-slash-reply")
    hash = { "id" => "https://remote.example.com/notes/slash-reply", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/posts/#{@root_post.slug}/" }

    assert Post.send(:handle_federated_object?, hash)
    assert_post_reply_to @root_post, Post.from_activitypub_object(hash)
  end

  test "a local post HTML URL resolves to its parent" do
    @root_post.update_columns(slug: "root-html-reply")
    hash = { "id" => "https://remote.example.com/notes/html-reply", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/posts/#{@root_post.slug}.html" }

    assert Post.send(:handle_federated_object?, hash)
    assert_post_reply_to @root_post, Post.from_activitypub_object(hash)
  end

  # 글 상세(`/posts/:id`는 SPA 셸 spa#show)는 .md 형식을 제공하지 않으므로 정규식도 받지 않는다.
  test "a local post Markdown URL is rejected" do
    @root_post.update_columns(slug: "root-markdown-reply")
    hash = { "id" => "https://remote.example.com/notes/post-markdown-reply", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/posts/#{@root_post.slug}.md" }

    assert_not Post.send(:handle_federated_object?, hash)
    assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
  end

  # Post도 default_scope 없이 discard하므로 행이 남아 FK 관점에서 유효한 대상이다.
  # 기사(#937)와 같게 find_by로 찾아 수락하는 현재 동작을 고정한다.
  test "a reply to a discarded local post still resolves to its parent" do
    @root_post.discard!
    hash = { "id" => "https://remote.example.com/notes/discarded-post", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/posts/#{@root_post.id}" }

    assert Post.send(:handle_federated_object?, hash)
    assert_post_reply_to @root_post, Post.from_activitypub_object(hash)
  end

  test "a host-only local URL is rejected" do
    hash = { "id" => "https://remote.example.com/notes/host-only", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}" }

    assert Post.send(:local_reply_target?, hash["inReplyTo"])
    assert_not Post.send(:handle_federated_object?, hash)
    assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
  end

  test "a missing local article is rejected instead of becoming a comment" do
    missing_id = Article.maximum(:id).to_i + 1_000
    hash = { "id" => "https://remote.example.com/notes/missing-article", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/articles/#{missing_id}" }

    assert_not Post.send(:handle_federated_object?, hash)
    assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
  end

  test "an existing remote comment can update after its local article is hard deleted" do
    article_url = "https://#{@local_host}/articles/#{@article.id}"
    reply = Post.create!(body: "원래 본문", fedipub_actor: fedipub_actors(:john_actor),
                         federated_url: "https://remote.example.com/notes/orphan-update",
                         article: @article, post_type: :comment)
    @article.destroy!

    assert_nil reply.reload.article_id

    hash = { "id" => reply.federated_url, "type" => "Note", "content" => "수정된 본문", "inReplyTo" => article_url }

    assert Post.send(:handle_federated_object?, hash)
    Post.handle_incoming_fediverse_data("type" => "Update", "object" => hash)

    assert_equal "수정된 본문", reply.reload.body
    assert_nil reply.article_id
  end

  # 원격 서버는 대개 fedipub이 발행한 기사 객체 id를 inReplyTo로 쓴다.
  test "an existing remote comment can update through the published article URL after a hard delete" do
    article_url = published_url("articles", @article.id)
    reply = Post.create!(body: "원래 본문", fedipub_actor: fedipub_actors(:john_actor),
                         federated_url: "https://remote.example.com/notes/orphan-published-update",
                         article: @article, post_type: :comment)
    @article.destroy!
    hash = { "id" => reply.federated_url, "type" => "Note", "content" => "수정된 본문", "inReplyTo" => article_url }

    assert Post.send(:handle_federated_object?, hash)
    Post.handle_incoming_fediverse_data("type" => "Update", "object" => hash)

    assert_equal "수정된 본문", reply.reload.body
    assert_nil reply.article_id
  end

  test "a discarded orphaned comment cannot use the orphaned comment exception" do
    article_url = "https://#{@local_host}/articles/#{@article.id}"
    reply = Post.create!(body: "원래 본문", fedipub_actor: fedipub_actors(:john_actor),
                         federated_url: "https://remote.example.com/notes/orphan-discarded",
                         article: @article, post_type: :comment)
    @article.destroy!
    reply.reload.discard!
    hash = { "id" => reply.federated_url, "content" => "되살리려는 수정", "inReplyTo" => article_url }

    assert_not Post.send(:handle_federated_object?, hash)
    assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
    assert_equal "원래 본문", reply.reload.body
  end

  test "a new remote comment to a hard-deleted local article is still rejected" do
    article_url = "https://#{@local_host}/articles/#{@article.id}"
    @article.destroy!
    hash = { "id" => "https://remote.example.com/notes/orphan-create", "content" => "새 댓글",
             "inReplyTo" => article_url }

    assert_not Post.send(:handle_federated_object?, hash)
    assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
    assert_raises(ActiveRecord::RecordNotFound) do
      Fedipub::Utils::Object.find_or_initialize!(hash.merge("type" => "Note"))
    end
  end

  test "an existing short post cannot use the orphaned comment exception" do
    article_url = "https://#{@local_host}/articles/#{@article.id}"
    post = Post.create!(body: "원격 원문", fedipub_actor: fedipub_actors(:john_actor),
                        federated_url: "https://remote.example.com/notes/not-a-comment")
    @article.destroy!
    hash = { "id" => post.federated_url, "content" => "수정된 본문", "inReplyTo" => article_url }

    assert_not Post.send(:handle_federated_object?, hash)
    assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
  end

  test "an orphaned comment cannot retarget an absent local post" do
    reply = Post.create!(body: "원래 본문", fedipub_actor: fedipub_actors(:john_actor),
                         federated_url: "https://remote.example.com/notes/orphan-post-retarget",
                         article: @article, post_type: :comment)
    @article.destroy!
    missing_post_id = Post.maximum(:id).to_i + 1_000
    hash = { "id" => reply.federated_url, "content" => "잘못된 수정",
             "inReplyTo" => "https://#{@local_host}/posts/#{missing_post_id}" }

    assert_not Post.send(:handle_federated_object?, hash)
    assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
    assert_equal "원래 본문", reply.reload.body
  end

  # Article 은 default_scope 없이 discard 하므로 삭제된 기사도 행이 남아 있다.
  # FK 관점에서 유효한 대상이므로 댓글로 받는다(#937).
  test "a reply to a discarded local article still resolves to a comment" do
    @article.discard!
    hash = { "id" => "https://remote.example.com/notes/discarded-article", "content" => "댓글",
             "inReplyTo" => "https://#{@local_host}/articles/#{@article.id}" }

    assert Post.send(:handle_federated_object?, hash)
    result = Post.from_activitypub_object(hash)

    assert_equal @article.id, result[:article_id]

    reply = Post.create!(result.merge(fedipub_actor: fedipub_actors(:john_actor)))

    assert_equal @article, reply.article
  end

  test "a local article public slug URL resolves to a comment" do
    hash = { "id" => "https://remote.example.com/notes/article-slug-reply", "content" => "답글",
             "inReplyTo" => Rails.application.routes.url_helpers.article_url(@article) }

    assert Post.send(:handle_federated_object?, hash)
    assert_article_comment_on @article, Post.from_activitypub_object(hash)
  end

  test "a local article Markdown URL resolves to a comment" do
    hash = { "id" => "https://remote.example.com/notes/article-markdown-reply", "content" => "답글",
             "inReplyTo" => Rails.application.routes.url_helpers.article_url(@article, format: :md) }

    assert Post.send(:handle_federated_object?, hash)
    assert_article_comment_on @article, Post.from_activitypub_object(hash)
  end

  test "a local article HTML URL resolves to a comment" do
    hash = { "id" => "https://remote.example.com/notes/article-html-reply", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/articles/#{@article.id}.html" }

    assert Post.send(:handle_federated_object?, hash)
    assert_article_comment_on @article, Post.from_activitypub_object(hash)
  end

  test "a local URL with a post path only in its query is rejected" do
    hash = { "id" => "https://remote.example.com/notes/query-target", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/unrelated?next=/posts/#{@root_post.id}" }

    assert_not Post.send(:handle_federated_object?, hash)
    assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
  end

  # 위 테스트는 path를 몰라서 거부되는지 query를 무시해서 거부되는지 구분하지 못한다.
  # 알려진 path와 함께 써서 query·fragment가 대상 판정에 끼지 않음을 고정한다.
  { "query" => "?next=", "fragment" => "#" }.each do |part, separator|
    test "a #{part} naming an existing post does not rescue an unknown post slug" do
      hash = { "id" => "https://remote.example.com/notes/#{part}-unknown", "content" => "답글",
               "inReplyTo" => "https://#{@local_host}/posts/no-such-post#{separator}/posts/#{@root_post.id}" }

      assert_not Post.send(:handle_federated_object?, hash)
      assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
    end

    test "a #{part} naming another post does not override the path slug" do
      @root_post.update_columns(slug: "root-#{part}-reply")
      hash = { "id" => "https://remote.example.com/notes/#{part}-override", "content" => "답글",
               "inReplyTo" => "https://#{@local_host}/posts/#{@root_post.slug}#{separator}/posts/#{@comment_post.id}" }

      assert Post.send(:handle_federated_object?, hash)
      assert_post_reply_to @root_post, Post.from_activitypub_object(hash)
    end
  end

  # ── host gate comes before path matching ────────────────────────────
  #
  # 경로가 실제 로컬 대상과 같아도 호스트가 원격이면 로컬로 풀지 않는다. 원격 부모를
  # 찾는 federated_url 조회로 넘어가고, 그런 부모가 없으니 답글 속성도 생기지 않는다.

  test "a remote host carrying a real local post slug is not resolved locally" do
    @root_post.update_columns(slug: "root-remote-host")
    hash = { "id" => "https://remote.example.com/notes/remote-host-slug", "content" => "답글",
             "inReplyTo" => "https://mastodon.example/posts/#{@root_post.slug}" }

    assert_not Post.send(:handle_federated_object?, hash)
    assert_no_reply_attributes Post.from_activitypub_object(hash)
  end

  test "a remote host carrying a real local article id is not resolved locally" do
    hash = { "id" => "https://remote.example.com/notes/remote-host-article", "content" => "답글",
             "inReplyTo" => "https://mastodon.example/articles/#{@article.id}" }

    assert_not Post.send(:handle_federated_object?, hash)
    assert_no_reply_attributes Post.from_activitypub_object(hash)
  end

  # local_reply_target 의 URI.parse 에는 rescue 가 없다. 파싱 불가 URL이 안전한 것은
  # local_reply_target? 가 먼저 false 를 돌려 이 호출까지 가지 않기 때문이므로, 순서를 고정한다.
  test "an unparseable URL is stopped by the host gate before path matching" do
    in_reply_to = "https://exa mple.com/posts/1"
    hash = { "id" => "https://remote.example.com/notes/invalid-host", "content" => "답글", "inReplyTo" => in_reply_to }

    assert_raises(URI::InvalidURIError) { Post.send(:local_reply_target, in_reply_to) }
    assert_not Post.send(:handle_federated_object?, hash)
    assert_no_reply_attributes Post.from_activitypub_object(hash)
  end

  # 부팅 시 막는 설정이지만(config/initializers/routes_default_host.rb), 런타임에 비어도
  # 빈 문자열과 비교해 원격으로 떨어질 뿐 예외를 내지 않는다.
  test "an unknown host is classified as remote without raising when the routing host is blank" do
    options = Rails.application.routes.default_url_options
    original_host = options[:host]
    options[:host] = nil
    hash = { "id" => "https://remote.example.com/notes/misconfigured", "content" => "답글",
             "inReplyTo" => "https://unknown.example/posts/#{@root_post.id}" }

    assert_not Post.send(:local_reply_target?, hash["inReplyTo"])
    assert_not Post.send(:handle_federated_object?, hash)
    assert_no_reply_attributes Post.from_activitypub_object(hash)
  ensure
    options[:host] = original_host if options
  end

  # ── local blog post public URL (/@user/blog/:slug) ──────────────────
  #
  # 우리가 내보내는 블로그 글의 AP url 이자, 부모 federated_url 이 없을 때의 inReplyTo 폴백이다
  # (Posts::Federation). url 을 inReplyTo 로 쓰는 구현의 로컬 답글도 받아야 한다(#1010).

  test "a local blog post public URL resolves to its parent" do
    blog = posts(:blog_published)
    hash = { "id" => "https://remote.example.com/notes/blog-reply", "content" => "답글",
             "inReplyTo" => blog.public_url }

    assert_match %r{/@john/blog/lf-published-fixture\z}, hash["inReplyTo"]
    assert Post.send(:handle_federated_object?, hash)
    assert_post_reply_to blog, Post.from_activitypub_object(hash)
  end

  test "a discarded blog post public URL still resolves to its parent" do
    blog = posts(:blog_published)
    blog.discard!
    hash = { "id" => "https://remote.example.com/notes/discarded-blog-reply", "content" => "답글",
             "inReplyTo" => blog.public_url }

    assert Post.send(:handle_federated_object?, hash)
    assert_post_reply_to blog, Post.from_activitypub_object(hash)
  end

  test "a blog username lookup preserves case" do
    blog = posts(:blog_published)
    hash = { "id" => "https://remote.example.com/notes/blog-username-case", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/@JOHN/blog/#{blog.slug}" }

    assert_not Post.send(:handle_federated_object?, hash)
    assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
  end

  test "a blog public URL with a dotted username resolves to its parent" do
    blog = posts(:blog_published)
    blog.user.update!(username: "john.doe")
    hash = { "id" => "https://remote.example.com/notes/blog-dotted-username", "content" => "답글",
             "inReplyTo" => blog.public_url }

    assert_includes hash["inReplyTo"], "/@john.doe/blog/"
    assert Post.send(:handle_federated_object?, hash)
    assert_post_reply_to blog, Post.from_activitypub_object(hash)
  end

  [ "%FF", "%00" ].each do |identifier|
    test "an invalid identifier #{identifier} logs a warning before rejection" do
      output = StringIO.new

      Post.stub(:logger, ActiveSupport::Logger.new(output)) do
        assert_nil Post.send(:unescape_identifier, identifier)
      end

      assert_includes output.string, "unescape_identifier: invalid UTF-8 or NUL in identifier"
      assert_includes output.string, identifier
    end
  end

  test "a local blog post URL with a percent-encoded Korean slug resolves to its parent" do
    blog = posts(:blog_published)
    blog.update_columns(slug: "발행된-긴-글")
    hash = { "id" => "https://remote.example.com/notes/blog-korean-reply", "content" => "답글",
             "inReplyTo" => blog.public_url }

    assert_includes hash["inReplyTo"], "%EB%B0%9C"
    assert Post.send(:handle_federated_object?, hash)
    assert_post_reply_to blog, Post.from_activitypub_object(hash)
  end

  # 블로그 상세처럼 대소문자가 달라진 slug 도 같은 글로 찾는다.
  test "a local blog post URL with a trailing slash and upcased slug resolves to its parent" do
    blog = posts(:blog_published)
    hash = { "id" => "https://remote.example.com/notes/blog-upcased-reply", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/@john/blog/LF-PUBLISHED-FIXTURE/" }

    assert Post.send(:handle_federated_object?, hash)
    assert_post_reply_to blog, Post.from_activitypub_object(hash)
  end

  # slug 는 전역 유일하지만, 작성자를 확인하지 않으면 다른 사용자 주소 아래로도 풀린다.
  test "a blog slug under another user's path is rejected" do
    hash = { "id" => "https://remote.example.com/notes/blog-wrong-user", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/@jane/blog/#{posts(:blog_published).slug}" }

    assert_not Post.send(:handle_federated_object?, hash)
    assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
  end

  {
    "unknown user" => "/@no-such-user/blog/lf-published-fixture",
    "unknown slug" => "/@john/blog/no-such-blog-post",
    "draft" => "/@john/blog/lf-draft-fixture",
    "short post slug" => "/@john/blog/%<short_slug>s",
    "undecodable slug" => "/@john/blog/%%FF",
    "NUL slug" => "/@john/blog/%%00",
    "undecodable username" => "/@%%C3%%28/blog/lf-published-fixture",
    "extension" => "/@john/blog/lf-published-fixture.html"
  }.each do |label, path_format|
    test "a local blog URL with #{label} is rejected as a missing target" do
      @root_post.update_columns(slug: "root-not-a-blog", user_id: users(:john).id)
      path = format(path_format, short_slug: @root_post.slug)
      hash = { "id" => "https://remote.example.com/notes/blog-missing", "content" => "답글",
               "inReplyTo" => "https://#{@local_host}#{path}" }

      assert Post.send(:local_reply_target?, hash["inReplyTo"])
      assert_not Post.send(:handle_federated_object?, hash)
      assert_raises(ActiveRecord::RecordNotFound) { Post.from_activitypub_object(hash) }
    end
  end

  # ── unparseable inReplyTo ───────────────────────────────────────────
  #
  # 파싱할 수 없는 URL은 로컬 대상일 수 없으므로 원격으로 분류되고, 그런 원격
  # 부모도 없으므로 인박스가 거부한다. from_activitypub_object 를 직접 불러도
  # 답글 속성은 생기지 않는다(#939).

  [ "https://exa mple.com/posts/1", "http://[bad/posts/1", "not a url" ].each do |in_reply_to|
    test "unparseable inReplyTo #{in_reply_to.inspect} is not local and yields no reply attributes" do
      hash = { "id" => "https://remote.example.com/notes/unparseable", "content" => "본문",
               "inReplyTo" => in_reply_to }

      assert_not Post.send(:local_reply_target?, in_reply_to)
      assert_not Post.send(:handle_federated_object?, hash)
      result = Post.from_activitypub_object(hash)

      assert_not result.key?(:parent_id)
      assert_not result.key?(:article_id)
    end
  end

  # ── federated parent without an article ─────────────────────────────
  #
  # fedipub 는 이 해시를 Update 수신(data_entity.rb assign_attributes)과 원격
  # 재동기화(update!)에도 그대로 쓴다. 키가 빠지면 기존 article_id 가 남으므로,
  # 부모에 기사가 없으면 nil 을 명시해 답글의 article_id 가 부모를 따르게 한다(#939).

  test "a federated parent without an article yields an explicit nil article_id" do
    parent = Post.create!(body: "기사 없는 원격 원문", fedipub_actor: fedipub_actors(:john_actor),
                          federated_url: "https://hackers.pub/ap/notes/no-article")
    hash = { "id" => "https://hackers.pub/ap/notes/no-article-reply", "content" => "답글",
             "inReplyTo" => "https://hackers.pub/ap/notes/no-article" }
    result = Post.from_activitypub_object(hash)

    assert_equal parent.id, result[:parent_id]
    assert result.key?(:article_id)
    assert_nil result[:article_id]
  end

  # 기사 연결이 끊기면 post_type 도 :comment 에서 내려야 한다. Post#type_article_post_as_comment
  # 는 생성 시에만 돌므로, Update 에서는 이 해시가 post_type 을 명시해야 한다.
  test "an Update clears a stale article_id and comment type when the parent has no article" do
    parent = Post.create!(body: "기사 없는 원격 원문", fedipub_actor: fedipub_actors(:john_actor),
                          federated_url: "https://hackers.pub/ap/notes/detached")
    reply = Post.create!(body: "답글", fedipub_actor: fedipub_actors(:john_actor), parent:,
                         federated_url: "https://hackers.pub/ap/notes/detached-reply", article: @article)

    assert_predicate reply, :comment?
    hash = { "id" => reply.federated_url, "content" => "수정된 답글", "inReplyTo" => parent.federated_url }

    reply.update!(Post.from_activitypub_object(hash))
    reply.reload

    assert_nil reply.article_id
    assert_equal parent.id, reply.parent_id
    assert_predicate reply, :short?
  end

  test "a local post without an article yields an explicit nil article_id and short type" do
    assert_nil @root_post.article_id
    hash = { "id" => "https://remote.example.com/notes/local-no-article", "content" => "답글",
             "inReplyTo" => "https://#{@local_host}/posts/#{@root_post.id}" }
    result = Post.from_activitypub_object(hash)

    assert_equal @root_post.id, result[:parent_id]
    assert result.key?(:article_id)
    assert_nil result[:article_id]
    assert_equal :short, result[:post_type]
  end

  test "an Update retargeted from a post to an article clears the stale parent_id" do
    parent = Post.create!(body: "원격 원문", fedipub_actor: fedipub_actors(:john_actor),
                          federated_url: "https://hackers.pub/ap/notes/retarget-parent")
    reply = Post.create!(body: "답글", fedipub_actor: fedipub_actors(:john_actor), parent:,
                         federated_url: "https://hackers.pub/ap/notes/retarget-reply")
    hash = { "id" => reply.federated_url, "content" => "기사에 단 댓글로 수정",
             "inReplyTo" => "https://#{@local_host}/articles/#{@article.id}" }

    reply.update!(Post.from_activitypub_object(hash))
    reply.reload

    assert_nil reply.parent_id
    assert_equal @article.id, reply.article_id
    assert_predicate reply, :comment?
  end

  # 원격 부모를 일시적으로 못 찾는 것(삭제·미수신)만으로 기존 연결을 끊지 않는다.
  # 새로 받는 객체는 부모 없이 저장되고, Update 는 기존 parent/article 을 유지한다.
  test "an Update with an unresolved inReplyTo keeps the existing parent and article" do
    parent = Post.create!(body: "원격 원문", fedipub_actor: fedipub_actors(:john_actor),
                          federated_url: "https://hackers.pub/ap/notes/keep-parent", article: @article)
    reply = Post.create!(body: "답글", fedipub_actor: fedipub_actors(:john_actor), parent:, article: @article,
                         federated_url: "https://hackers.pub/ap/notes/keep-reply")
    hash = { "id" => reply.federated_url, "content" => "수정된 답글",
             "inReplyTo" => "https://hackers.pub/ap/notes/unknown-parent" }

    reply.update!(Post.from_activitypub_object(hash))
    reply.reload

    assert_equal parent.id, reply.parent_id
    assert_equal @article.id, reply.article_id
    assert_predicate reply, :comment?
  end

  # ── hashtag parsing ─────────────────────────────────────────────────

  test "hashtags are stripped of leading # deduplicated and comma-joined" do
    hash = { "id" => "https://remote.example.com/notes/tags", "content" => "본문",
             "tag" => [
               { "type" => "Hashtag", "name" => "#ruby" },
               { "type" => "Hashtag", "name" => "rails" },
               { "type" => "Hashtag", "name" => "#ruby" },
               { "type" => "Mention", "name" => "@someone" }
             ] }
    result = Post.from_activitypub_object(hash)

    assert_equal "ruby, rails", result[:tag_list]
  end

  test "tag_list is absent when there are no hashtags" do
    hash = { "id" => "https://remote.example.com/notes/notags", "content" => "본문" }
    result = Post.from_activitypub_object(hash)

    assert_not result.key?(:tag_list)
  end

  # ── federated_url / missing id ──────────────────────────────────────

  test "federated_url mirrors the object id and is nil when id is missing" do
    with_id = Post.from_activitypub_object({ "id" => "https://remote.example.com/notes/c", "content" => "본문" })
    without_id = Post.from_activitypub_object({ "content" => "본문" })

    assert_equal "https://remote.example.com/notes/c", with_id[:federated_url]
    assert_nil without_id[:federated_url]
  end

  # ── object/array/Link inReplyTo ─────────────────────────────────────
  #
  # AS2 의 inReplyTo 는 URL 문자열 외에 Object({"id" => ...}), Link({"href" => ...}),
  # 그리고 그 배열로도 온다. 해시를 그대로 to_s 하면 파싱 불가 URL이 되어 정상
  # 답글이 거부되므로, 모든 모양이 문자열과 같은 결과를 내야 한다(#1017).

  {
    "object" => ->(url) { { "id" => url, "type" => "Note" } },
    "Link" => ->(url) { { "type" => "Link", "href" => url } },
    "array of strings" => ->(url) { [ url ] },
    "array of objects" => ->(url) { [ { "id" => url, "type" => "Note" } ] },
    "array with leading blanks" => ->(url) { [ "", { "id" => "" }, url ] },
    "object with blank href" => ->(url) { { "href" => "", "id" => url } }
  }.each do |shape, wrap|
    test "#{shape} inReplyTo to a local article resolves like a string" do
      hash = { "id" => "https://remote.example.com/notes/#{shape.parameterize}", "content" => "댓글",
               "inReplyTo" => wrap.call("https://#{@local_host}/articles/#{@article.id}") }

      assert Post.send(:handle_federated_object?, hash)
      result = Post.from_activitypub_object(hash)

      assert_equal @article.id, result[:article_id]
      assert_nil result[:parent_id]
      assert_equal :comment, result[:post_type]
    end

    test "#{shape} inReplyTo to a federated parent resolves like a string" do
      parent = Post.create!(body: "원격 부모", fedipub_actor: fedipub_actors(:john_actor),
                            federated_url: "https://hackers.pub/ap/notes/#{shape.parameterize}", article: @article)
      hash = { "id" => "https://hackers.pub/ap/notes/#{shape.parameterize}-reply", "content" => "답글",
               "inReplyTo" => wrap.call(parent.federated_url) }

      assert Post.send(:handle_federated_object?, hash)
      result = Post.from_activitypub_object(hash)

      assert_equal parent.id, result[:parent_id]
      assert_equal @article.id, result[:article_id]
      assert_equal :comment, result[:post_type]
    end
  end

  test "an empty inReplyTo array is treated as an original post" do
    hash = { "id" => "https://remote.example.com/notes/empty-array", "content" => "원문", "inReplyTo" => [] }

    assert Post.send(:handle_federated_object?, hash)
    assert_not Post.from_activitypub_object(hash).key?(:parent_id)
  end

  # 답글 대상을 줬지만 URL을 뽑을 수 없으면 원문으로 수락하지 않는다. 받아들이면
  # 잘못된 답글이 최상위 포스트로 노출된다.
  [ {}, { "type" => "Note" }, [ { "type" => "Note" } ] ].each do |in_reply_to|
    test "structured inReplyTo without href or id #{in_reply_to.inspect} is rejected" do
      hash = { "id" => "https://remote.example.com/notes/no-target-url", "content" => "답글", "inReplyTo" => in_reply_to }

      assert_not Post.send(:handle_federated_object?, hash)
    end
  end

  # ── no inReplyTo → no reply attributes ──────────────────────────────

  test "an object without inReplyTo carries no reply attributes" do
    result = Post.from_activitypub_object({ "id" => "https://remote.example.com/notes/root", "content" => "원문" })

    assert_not result.key?(:parent_id)
    assert_not result.key?(:article_id)
    assert_not result.key?(:post_type)
  end

  private

  # 로컬 Post 답글: 부모를 가리키고 article_id·post_type은 부모의 기사 연결을 따른다
  # (기사 있으면 :comment, 없으면 :short).
  def assert_post_reply_to(parent, result)
    assert_equal parent.id, result[:parent_id]
    assert result.key?(:article_id)
    if parent.article_id
      assert_equal parent.article_id, result[:article_id]
      assert_equal :comment, result[:post_type]
    else
      assert_nil result[:article_id]
      assert_equal :short, result[:post_type]
    end
  end

  # 기사 댓글: 기사를 가리키고, 부모 Post 연결은 nil 로 명시한다.
  def assert_article_comment_on(article, result)
    assert_equal article.id, result[:article_id]
    assert result.key?(:parent_id)
    assert_nil result[:parent_id]
    assert_equal :comment, result[:post_type]
  end

  def assert_no_reply_attributes(result)
    assert_not result.key?(:parent_id)
    assert_not result.key?(:article_id)
    assert_not result.key?(:post_type)
  end

  # fedipub가 발행하는 AP id와 같은 경로를 쓴다(config/fedipub.yml의 server_routes_path).
  # 호스트는 앱 호스트로 붙인다: test 환경의 fedipub site_host(localhost)는 앱 호스트와
  # 다르지만, production에서는 둘 다 ruby-news.dev다.
  def published_url(type, id)
    path = Fedipub::Engine.routes.url_helpers.server_published_path(publishable_type: type, id:)
    "https://#{@local_host}#{path}"
  end
end
