# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 프로필 카드 API. params: viewer(로그인 사용자, 없으면 nil). 카운트·handle 규칙은 예전 Rails 프로필 화면과 같았다.
class ProfileSerializer
  include Alba::Resource
  attributes :username, :name, :avatar_url

  attribute :followers_count do |user|
    user.fedipub_actor&.followers&.count || 0
  end

  attribute :following_count do |user|
    user.fedipub_actor&.follows&.count || 0
  end

  attribute :fediverse_handle do |user|
    FediverseHandles.for_username(user.username) if user.fedipub_actor
  end

  attribute :own do |user|
    params[:viewer] == user
  end
end
