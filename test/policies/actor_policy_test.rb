# frozen_string_literal: true

require "test_helper"

class ActorPolicyTest < ActiveSupport::TestCase
  test "actor 조회는 누구나 할 수 있다" do
    assert_predicate ActorPolicy.new(nil, fedipub_actors(:jane_actor)), :lookup?
  end
end
