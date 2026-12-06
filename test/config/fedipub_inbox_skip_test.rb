# frozen_string_literal: true

require "test_helper"

# config/initializers/fedipub.rb의 SkipBrokenInboxHosts(#1166).
class FedipubInboxSkipTest < ActiveSupport::TestCase
  setup do
    following = Fedipub::Following.create!(
      actor: fedipub_actors(:korean_user_actor),
      target_actor: users(:admin).fedipub_actor,
      status: :pending
    )
    @activity = following.follow_activity
  end

  test "반복 410을 내는 inbox 주소는 정확히 일치할 때만 배달하지 않는다" do
    assert_empty delivered_to("https://hl.pkgu.net/@pkgupdt/inbox")
  end

  test "같은 호스트의 다른 inbox와 다른 수신처에는 배달한다" do
    %w[
      https://hl.pkgu.net/@someone/inbox
      https://hl.pkgu.net/inbox
      https://hl.pkgu.net/@pkgupdt/inbox?x=1
      https://mastodon.social/inbox
    ].each do |url|
      assert_equal [ url ], delivered_to(url), url
    end
  end

  test "Threads 호스트 제외는 그대로다" do
    assert_empty delivered_to("https://www.threads.net/ap/users/1/inbox")
  end

  private

  def delivered_to(inbox_url)
    delivered = []
    Fediverse::Notifier.stub(:deliver_to_inbox, ->(_activity, url) { delivered << url }) do
      Fedipub::NotifyInboxJob.perform_now(@activity, inbox_url)
    end
    delivered
  end
end
