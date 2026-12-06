# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 로컬 회원의 연합우주 handle(@username@site_host).
module FediverseHandles
  class << self
    #: () -> String?
    def host
      URI.parse(Fedipub.configuration.site_host).host
    end

    #: (String) -> String
    def for_username(username)
      "@#{username}@#{host}"
    end
  end
end
