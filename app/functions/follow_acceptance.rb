# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 팔로우 요청 수락. HTML(FollowingsController), API(Api::V1::FollowingsController),
# 봇 자동 수락(User#accept_follow)이 같은 잠금·멱등 규칙을 쓴다.
module FollowAcceptance
  class << self
    # 이미 수락된 요청은 Accept activity를 다시 보내지 않고 성공으로 본다(두 탭에서 동시에 수락하는 경우).
    # follow_activity를 이미 가진 호출자(after_followed 콜백)는 넘겨서 다시 조회하지 않는다.
    # 넘기는 쪽이 그 following의 Follow activity임을 보장한다(여기서는 다시 확인하지 않는다).
    #: (Fedipub::Following following, ?follow_activity: Fedipub::Activity?) -> bool
    def accept(following, follow_activity: nil)
      following.with_lock do
        next true if following.accepted?

        activity = follow_activity || following.follow_activity
        activity.present? && following.accept!(follow_activity: activity).present?
      end
    end
  end
end
