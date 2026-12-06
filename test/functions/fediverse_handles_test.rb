# frozen_string_literal: true

require "test_helper"

class FediverseHandlesTest < ActiveSupport::TestCase
  test "for_username joins username and the site host" do
    host = URI.parse(Fedipub.configuration.site_host).host

    assert_equal "@john@#{host}", FediverseHandles.for_username("john")
  end
end
