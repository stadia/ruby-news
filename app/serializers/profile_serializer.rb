# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 프로필 카드 API. params: viewer(로그인 사용자, 없으면 nil). 카운트·handle은 Views::Profiles::Show와 같은 규칙이다.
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
    "@#{user.username}@#{URI.parse(Fedipub.configuration.site_host).host}" if user.fedipub_actor
  end

  attribute :own do |user|
    params[:viewer] == user
  end
end
