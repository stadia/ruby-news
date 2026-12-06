# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 팔로워·팔로잉 한 줄(Fedipub::Following). params: direction(:followers | :following).
# actor 선택·handle·아바타 규칙은 Views::Profiles::FollowList와 같다.
class FollowItemSerializer
  include Alba::Resource

  attribute :id, &:to_param
  attributes :status

  attribute :actor do |following|
    actor = params[:direction] == :followers ? following.actor : following.target_actor
    local = actor.server.blank? || actor.server == URI.parse(Fedipub.configuration.site_host).host
    user = actor.entity if local
    entity = actor.entity if actor.local?
    avatar_url = entity.avatar_url if entity.respond_to?(:avatar_url) && entity.avatar_attached?
    {
      name: actor.name.presence || actor.username,
      handle: local ? "@#{actor.username}" : "@#{actor.username}@#{actor.server}",
      avatar_url: avatar_url || actor.extensions&.dig("icon", "url"),
      profile_path: (user ? "/@#{user.username}" : nil)
    }
  end
end
