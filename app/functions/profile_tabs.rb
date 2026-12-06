# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 프로필 탭(공개·본인 전용)의 라우트·셸·API 접근 제어 기준을 한곳에서 정한다.
# config/routes.rb, SpaController, Api::V1::UsersController가 같은 분류를 참조한다.
# 새 탭을 추가할 때는 ProfileActivity, Api::V1::UsersController::FOLLOW_ASSOCIATIONS,
# 번역 키(profiles.activity_tabs), SPA(web/)도 함께 맞추고, routes.rb가 부팅 시점에
# 상수를 읽으므로 개발 서버 재시작이 필요할 수 있다.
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
  end
end
