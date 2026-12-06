# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 팔로우 요청 수락. HTML(FollowingsController)과 API(Api::V1::FollowingsController)가 같이 쓴다.
module FollowAcceptance
  class << self
    # 이미 수락된 요청은 Accept activity를 다시 보내지 않고 성공으로 본다(두 탭에서 동시에 수락하는 경우).
    #: (Fedipub::Following following) -> bool
    def accept(following)
      following.with_lock do
        next true if following.accepted?

        follow_activity = following.follow_activity
        follow_activity.present? && following.accept!(follow_activity:).present?
      end
    end
  end
end
