# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 프로필 탭(공개·본인 전용)의 단일 진실 공급원.
# config/routes.rb, SpaController, Api::V1::UsersController가 같은 분류를 참조해
# 새 본인 전용 탭을 추가할 때 라우트·셸·API 접근 제어가 어긋나는 것(fail-open)을 막는다.
module ProfileTabs
  PUBLIC = %w[posts comments blog boosts].freeze
  OWN_ONLY_ACTIVITY = %w[likes].freeze
  FOLLOWS = %w[followers following].freeze
  OWN_ONLY = (OWN_ONLY_ACTIVITY + FOLLOWS).freeze
  ACTIVITY = (PUBLIC + OWN_ONLY_ACTIVITY).freeze
  ALL = (PUBLIC + OWN_ONLY).freeze

  ACTIVITY_PATTERN = Regexp.union(ACTIVITY)
  FOLLOWS_PATTERN = Regexp.union(FOLLOWS)

  class << self
    #: (String? tab) -> bool
    def own_only?(tab)
      OWN_ONLY.include?(tab.to_s)
    end

    #: (String? tab) -> bool
    def public?(tab)
      PUBLIC.include?(tab.to_s)
    end

    #: (String? tab) -> bool
    def valid?(tab)
      ALL.include?(tab.to_s)
    end
  end
end
