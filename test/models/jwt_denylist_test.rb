# frozen_string_literal: true

require "test_helper"

class JwtDenylistTest < ActiveSupport::TestCase
  test "includes denylist revocation strategy" do
    assert_includes JwtDenylist.included_modules,
                    Devise::JWT::RevocationStrategies::Denylist
  end
end
