# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# fedipub 0.12에서 빠진 Fedipub::Client::ActivityPolicy를 옮겨 왔다(클라이언트는 fedipub-frontend 젬으로 분리).
# Api::V1::FeedController#show는 상속한 show?(항상 true)를 쓰고, 로그인은 authenticate_user!가 막는다.
# 원본의 feed?는 지운 클라이언트 뷰만 불러서 옮기지 않았다.
class ActivityPolicy < Fedipub::FedipubPolicy
end
