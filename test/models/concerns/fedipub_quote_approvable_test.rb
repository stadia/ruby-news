# frozen_string_literal: true

require "test_helper"

class FedipubQuoteApprovableTest < ActiveSupport::TestCase
  setup do
    @remote_actor = Fedipub::Actor.create!(
      username: "quoter",
      server: "remote.example",
      name: "Remote Quoter",
      federated_url: "https://remote.example/users/quoter",
      inbox_url: "https://remote.example/users/quoter/inbox",
      outbox_url: "https://remote.example/users/quoter/outbox",
      followers_url: "https://remote.example/users/quoter/followers",
      followings_url: "https://remote.example/users/quoter/following",
      profile_url: "https://remote.example/@quoter",
      actor_type: "Person",
      local: false
    )
  end

  def build_quote_request(target, instrument: nil, id_suffix: SecureRandom.hex(4))
    instrument_value = if instrument == :default
      {
        "type" => "Note",
        "id" => "https://remote.example/users/quoter/statuses/#{id_suffix}",
        "attributedTo" => @remote_actor.federated_url,
        "content" => "Quoting this!",
        "quote" => target.federated_url
      }
    else
      instrument
    end

    {
      "@context" => [
        "https://www.w3.org/ns/activitystreams",
        { "QuoteRequest" => "https://w3id.org/fep/044f#QuoteRequest" }
      ],
      "type" => "QuoteRequest",
      "id" => "https://remote.example/users/quoter/statuses/#{id_suffix}/quote",
      "actor" => @remote_actor.federated_url,
      "object" => target.federated_url,
      "to" => [ target.fedipub_actor.federated_url ],
      "instrument" => instrument_value
    }
  end

  def create_federated_article(title_ko: "루비 뉴스 기사", slug: "ruby-quote-#{SecureRandom.hex(4)}")
    suffix = SecureRandom.hex(4)
    Article.create!(
      url: "https://example.com/ruby-quote-#{suffix}",
      origin_url: "https://example.com/ruby-quote-#{suffix}",
      title: "Ruby Quote Article",
      title_ko:,
      slug:,
      user: users(:admin)
    )
  end

  def create_federated_post(status: :published, post_type: :short, article: nil)
    attrs = {
      body: "<p>인용 테스트 글</p>",
      user: users(:john),
      fedipub_actor: fedipub_actors(:john_actor),
      status:,
      post_type:,
      article:
    }
    if post_type == :blog
      attrs[:title] = "블로그 제목"
      attrs[:published_at] = Time.current if status == :published
    end
    Post.create!(attrs)
  end

  test "공개 기사는 PublishableResource에 PUBLIC 자동 승인 정책과 @context를 직렬화한다" do
    article = create_federated_article
    serialized = Fedipub::Server::PublishableResource.new(article).serializable_hash

    assert_equal [ Fediverse::Collection::PUBLIC ], serialized.dig(:interactionPolicy, :canQuote, :automaticApproval)
    assert serialized[:@context].any? { |entry| entry.is_a?(Hash) && entry.key?(:interactionPolicy) }
  end

  test "공개 기사에 Inbox로 인용 요청이 들어오면 ApprovalStamp와 Accept를 생성한다" do
    article = create_federated_article
    payload = build_quote_request(article, instrument: :default)

    Fediverse::Request.stub(:dereference, ->(value) { value }) do
      assert_difference("Fedipub::ApprovalStamp.count", 1) do
        assert Fediverse::Inbox.dispatch_request(payload)
      end
    end

    request = Fedipub::Activity.find_by!(action: "QuoteRequest", federated_url: payload["id"])
    stamp = Fedipub::ApprovalStamp.last

    assert_equal "QuoteAuthorization", stamp.approval_type
    assert_equal article, stamp.interaction_target
    assert_equal article.fedipub_actor, stamp.fedipub_actor
    assert_equal payload.dig("instrument", "id"), stamp.interacting_object_url

    accept = Fedipub::Activity.find_by(action: "Accept", entity: request)

    assert_not_nil accept
    assert_equal article.fedipub_actor, accept.actor
    assert_equal [ @remote_actor.federated_url ], accept.to
    assert_equal stamp.federated_url, accept.result
  end

  test "폐기되거나 slug가 비어 있는 기사는 PUBLIC 자동 승인을 광고하지 않고 인용 요청 수신 시 Reject를 생성한다" do
    discarded = create_federated_article
    discarded.discard!

    assert_equal [ discarded.fedipub_actor.federated_url ], discarded.interaction_policy.dig(:interactionPolicy, :canQuote, :automaticApproval)

    payload = build_quote_request(discarded, instrument: :default)
    request = nil
    assert_no_difference("Fedipub::ApprovalStamp.count") do
      request = Fedipub::ActivityHandlers::QuoteRequestHandler.perform(payload)
    end

    reject = Fedipub::Activity.find_by(action: "Reject", entity: request)

    assert_not_nil reject
    assert_equal discarded.fedipub_actor, reject.actor
    assert_equal [ @remote_actor.federated_url ], reject.to
    assert_nil Fedipub::Activity.find_by(action: "Accept", entity: request)

    unsluggified = create_federated_article
    unsluggified.update_columns(slug: nil)

    assert_equal [ unsluggified.fedipub_actor.federated_url ], unsluggified.interaction_policy.dig(:interactionPolicy, :canQuote, :automaticApproval)

    payload2 = build_quote_request(unsluggified, instrument: :default)
    request2 = nil
    assert_no_difference("Fedipub::ApprovalStamp.count") do
      request2 = Fedipub::ActivityHandlers::QuoteRequestHandler.perform(payload2)
    end

    assert_not_nil Fedipub::Activity.find_by(action: "Reject", entity: request2)
  end

  test "발행된 공개 글과 댓글은 PUBLIC 자동 승인 정책을 광고하고 인용 요청 수신 시 ApprovalStamp와 Accept를 생성한다" do
    post = create_federated_post
    policy = post.interaction_policy

    assert_equal [ Fediverse::Collection::PUBLIC ], policy.dig(:interactionPolicy, :canQuote, :automaticApproval)

    payload = build_quote_request(post, instrument: :default)
    request = nil
    assert_difference("Fedipub::ApprovalStamp.count", 1) do
      request = Fedipub::ActivityHandlers::QuoteRequestHandler.perform(payload)
    end

    stamp = Fedipub::ApprovalStamp.last

    assert_equal post, stamp.interaction_target
    assert_equal payload.dig("instrument", "id"), stamp.interacting_object_url

    accept = Fedipub::Activity.find_by(action: "Accept", entity: request)

    assert_not_nil accept
    assert_equal post.fedipub_actor, accept.actor
    assert_equal [ @remote_actor.federated_url ], accept.to
    assert_equal stamp.federated_url, accept.result

    comment = create_federated_post(post_type: :comment, article: articles(:ruby_article))
    comment_payload = build_quote_request(comment, instrument: :default)

    assert_difference("Fedipub::ApprovalStamp.count", 1) do
      Fedipub::ActivityHandlers::QuoteRequestHandler.perform(comment_payload)
    end
  end

  test "초안 또는 폐기된 글은 PUBLIC 자동 승인을 광고하지 않고 인용 요청 수신 시 Reject를 생성한다" do
    draft = create_federated_post(status: :draft, post_type: :blog)

    assert_equal [ draft.fedipub_actor.federated_url ], draft.interaction_policy.dig(:interactionPolicy, :canQuote, :automaticApproval)
    assert_not draft.quote_approvable?

    discarded = create_federated_post(status: :published, post_type: :blog)
    discarded.discard!

    assert_equal [ discarded.fedipub_actor.federated_url ], discarded.interaction_policy.dig(:interactionPolicy, :canQuote, :automaticApproval)

    payload = build_quote_request(discarded, instrument: :default)
    request = nil
    assert_no_difference("Fedipub::ApprovalStamp.count") do
      request = Fedipub::ActivityHandlers::QuoteRequestHandler.perform(payload)
    end

    assert_not_nil Fedipub::Activity.find_by(action: "Reject", entity: request)
  end

  test "instrument가 요청자 출처의 문자열 URL인 인용 요청도 승인한다" do
    post = create_federated_post
    quote_url = "https://remote.example/users/quoter/statuses/str-url"
    payload = build_quote_request(post, instrument: quote_url)

    request = nil
    assert_difference("Fedipub::ApprovalStamp.count", 1) do
      request = Fedipub::ActivityHandlers::QuoteRequestHandler.perform(payload)
    end

    assert_equal quote_url, Fedipub::ApprovalStamp.last.interacting_object_url
    assert_not_nil Fedipub::Activity.find_by(action: "Accept", entity: request)
  end

  [
    [ "nil", nil ],
    [ "배열", [ "https://remote.example/users/quoter/statuses/arr" ] ],
    [ "비 http 스킴", "javascript:alert(1)" ],
    [ "다른 호스트 URL", "https://other.example/users/someone/statuses/1" ],
    [ "문자열이 아닌 Hash id", { "id" => { "nested" => "https://remote.example/1" } } ]
  ].each do |label, invalid_instrument|
    test "instrument가 #{label}이면 예외 대신 Reject로 응답한다" do
      post = create_federated_post
      payload = build_quote_request(post, instrument: invalid_instrument)

      request = nil
      assert_no_difference("Fedipub::ApprovalStamp.count") do
        request = Fedipub::ActivityHandlers::QuoteRequestHandler.perform(payload)
      end

      assert_not_nil Fedipub::Activity.find_by(action: "Reject", entity: request)
      assert_nil Fedipub::Activity.find_by(action: "Accept", entity: request)
    end
  end

  test "fedipub_actor가 없으면 경고 로그를 남기고 예외 없이 건너뛴다" do
    post = create_federated_post
    request = Fedipub::Activity.new(id: 999, actor: @remote_actor, entity: post, action: "QuoteRequest")
    output = StringIO.new

    post.stub(:fedipub_actor, nil) do
      Rails.stub(:logger, ActiveSupport::Logger.new(output)) do
        assert_no_difference("Fedipub::ApprovalStamp.count") do
          assert_no_difference("Fedipub::Activity.count") do
            post.on_new_quote_request(request)
          end
        end
      end
    end

    assert_includes output.string, "missing fedipub_actor"
  end
end
