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
end
