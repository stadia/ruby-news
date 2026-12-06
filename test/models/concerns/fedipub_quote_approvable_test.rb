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

  def create_federated_article(title_ko: "루비 뉴스 기사")
    suffix = SecureRandom.hex(4)
    Article.create!(
      url: "https://example.com/ruby-quote-#{suffix}",
      origin_url: "https://example.com/ruby-quote-#{suffix}",
      title: "Ruby Quote Article",
      title_ko:,
      slug: "ruby-quote-#{suffix}",
      user: users(:admin)
    )
  end

  def create_federated_post(status: :published, post_type: :short)
    attrs = {
      body: "<p>인용 테스트 글</p>",
      user: users(:john),
      fedipub_actor: fedipub_actors(:john_actor),
      status:,
      post_type:
    }
    if post_type == :blog
      attrs[:title] = "블로그 제목"
      attrs[:published_at] = Time.current if status == :published
    end
    Post.create!(attrs)
  end

  test "공개 기사는 PUBLIC 자동 승인 정책을 광고하고 인용 요청 수신 시 ApprovalStamp와 Accept를 생성한다" do
    article = create_federated_article
    policy = article.interaction_policy

    assert_equal [ Fediverse::Collection::PUBLIC ], policy.dig(:interactionPolicy, :canQuote, :automaticApproval)

    payload = build_quote_request(article, instrument: :default)
    request = nil
    assert_difference("Fedipub::ApprovalStamp.count", 1) do
      request = Fedipub::ActivityHandlers::QuoteRequestHandler.perform(payload)
    end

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

  test "폐기된 기사는 PUBLIC 자동 승인을 광고하지 않고 인용 요청 수신 시 Reject를 생성한다" do
    article = create_federated_article
    article.discard!

    policy = article.interaction_policy

    assert_equal [ article.fedipub_actor.federated_url ], policy.dig(:interactionPolicy, :canQuote, :automaticApproval)

    payload = build_quote_request(article, instrument: :default)
    request = nil
    assert_no_difference("Fedipub::ApprovalStamp.count") do
      request = Fedipub::ActivityHandlers::QuoteRequestHandler.perform(payload)
    end

    reject = Fedipub::Activity.find_by(action: "Reject", entity: request)

    assert_not_nil reject
    assert_equal article.fedipub_actor, reject.actor
    assert_equal [ @remote_actor.federated_url ], reject.to
    assert_nil Fedipub::Activity.find_by(action: "Accept", entity: request)
  end

  test "발행된 공개 글은 PUBLIC 자동 승인 정책을 광고하고 인용 요청 수신 시 ApprovalStamp와 Accept를 생성한다" do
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

  test "instrument가 문자열 URL인 인용 요청도 승인한다" do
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

  test "instrument가 비어 있는 인용 요청은 예외 대신 Reject로 응답한다" do
    post = create_federated_post
    payload = build_quote_request(post, instrument: nil)

    request = nil
    assert_no_difference("Fedipub::ApprovalStamp.count") do
      request = Fedipub::ActivityHandlers::QuoteRequestHandler.perform(payload)
    end

    assert_not_nil Fedipub::Activity.find_by(action: "Reject", entity: request)
    assert_nil Fedipub::Activity.find_by(action: "Accept", entity: request)
  end
end
