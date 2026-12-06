# frozen_string_literal: true

require "test_helper"

class PostMentionsTest < ActiveSupport::TestCase
  setup do
    @parent = Post.create!(body: "부모", user: users(:jane))
    @actor = users(:jane).fedipub_actor
    @link = %(<a href="#{@actor.profile_url}">#{@actor.short_at_address}</a>)
  end

  test "로컬 부모면 본문 앞에 짧은 주소 멘션 링크를 넣는다" do
    assert_equal "#{@link} 답글", PostMentions.with_parent_mention(body: "답글", parent_id: @parent.id)
  end

  test "본문에 멘션 텍스트가 있으면 그 자리를 링크로 바꾼다" do
    body = "안녕 #{@actor.short_at_address} 반가워"

    assert_equal "안녕 #{@link} 반가워", PostMentions.with_parent_mention(body:, parent_id: @parent.id)
  end

  test "이미 profile_url이 있으면 그대로 둔다" do
    body = %(<a href="#{@actor.profile_url}">제인</a> 답글)

    assert_equal body, PostMentions.with_parent_mention(body:, parent_id: @parent.id)
  end

  test "원격 부모면 전체 주소로 멘션한다" do
    actor = Fedipub::Actor.create!(federated_url: "https://remote.example/users/alice", username: "alice", name: "Alice",
                                   server: "remote.example", inbox_url: "https://remote.example/users/alice/inbox",
                                   outbox_url: "https://remote.example/users/alice/outbox",
                                   profile_url: "https://remote.example/@alice", actor_type: "Person", local: false)
    parent = Post.create!(body: "원격 부모", fedipub_actor: actor, federated_url: "https://remote.example/notes/1")

    assert_equal %(<a href="https://remote.example/@alice">@alice@remote.example</a> 답글),
                 PostMentions.with_parent_mention(body: "답글", parent_id: parent.id)
  end

  test "보이는 본문이 없거나 부모가 없으면 그대로 둔다" do
    assert_equal "<p></p>", PostMentions.with_parent_mention(body: "<p></p>", parent_id: @parent.id)
    assert_equal "답글", PostMentions.with_parent_mention(body: "답글", parent_id: nil)
    assert_equal "답글", PostMentions.with_parent_mention(body: "답글", parent_id: Post.maximum(:id).to_i + 1)
  end

  test "HTML 속성 안의 주소는 링크로 바꾸지 않고 앞에 부모 멘션을 붙인다" do
    body = %(<p title="#{@actor.at_address}">답글</p>)
    result = PostMentions.with_parent_mention(body:, parent_id: @parent.id)

    assert_equal "#{@link} #{body}", result
  end

  test "다른 작성자 주소의 접두사를 부모 멘션으로 바꾸지 않는다" do
    body = "<p>안녕 #{@actor.short_at_address}tte 반가워</p>"
    result = PostMentions.with_parent_mention(body:, parent_id: @parent.id)

    assert_equal "#{@link} #{body}", result
  end

  test "한국어 조사·마침표·쉼표 앞의 멘션은 제자리에서 링크로 바꾼다" do
    assert_equal "<p>안녕 #{@link}님 감사합니다</p>",
                 PostMentions.with_parent_mention(body: "<p>안녕 #{@actor.short_at_address}님 감사합니다</p>", parent_id: @parent.id)
    assert_equal "<p>고마워요 #{@link}.</p>",
                 PostMentions.with_parent_mention(body: "<p>고마워요 #{@actor.short_at_address}.</p>", parent_id: @parent.id)
    assert_equal "<p>#{@link}, 반가워요</p>",
                 PostMentions.with_parent_mention(body: "<p>#{@actor.short_at_address}, 반가워요</p>", parent_id: @parent.id)
  end

  test "코드 블록이나 링크 안의 주소는 치환하지 않고 앞에 부모 멘션을 붙인다" do
    body = "<p><code>#{@actor.short_at_address}</code> 예시</p>"

    assert_equal "#{@link} #{body}", PostMentions.with_parent_mention(body:, parent_id: @parent.id)
  end
end
