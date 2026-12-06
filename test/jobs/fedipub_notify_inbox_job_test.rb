# typed: false
# frozen_string_literal: true
# rbs_inline: enabled

require "test_helper"

class FedipubNotifyInboxJobTest < ActiveSupport::TestCase
  test "inbox host filter wraps the fedipub job's positional perform arguments" do
    perform = Fedipub::NotifyInboxJob.instance_method(:perform)
    gem_perform = perform.super_method

    assert_equal SkipBrokenInboxHosts, perform.owner
    assert_equal Fedipub::NotifyInboxJob, gem_perform.owner
    assert_equal %i[req opt], gem_perform.parameters.map(&:first)
  end

  test "반복 410을 내는 inbox 주소는 정확히 일치할 때만 배달하지 않고 사유를 남긴다" do
    logs = []

    Rails.logger.stub(:info, ->(&block) { logs << block.call }) do
      assert_empty delivered_to("https://hl.pkgu.net/@pkgupdt/inbox")
    end

    assert_includes logs, "Skipping federated delivery to https://hl.pkgu.net/@pkgupdt/inbox (skipped inbox url)"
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
    @activity ||= Fedipub::Following.create!(
      actor: fedipub_actors(:korean_user_actor),
      target_actor: users(:admin).fedipub_actor,
      status: :pending
    ).follow_activity
    delivered = []
    Fediverse::Notifier.stub(:deliver_to_inbox, ->(_activity, url) { delivered << url }) do
      Fedipub::NotifyInboxJob.perform_now(@activity, inbox_url)
    end
    delivered
  end
end
