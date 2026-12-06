# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SpaMeta의 프로필(/@user, /@user/{posts,comments,blog,boosts,likes,followers,following}) 부분. SpaMeta가 include한다.
module SpaProfileMeta
  private

  # 제목은 예전 Rails 프로필 화면과 같다. tab은 탭 경로면 탭 이름, /@user면 nil이다.
  #: (User user, tab: String?) -> SpaMeta::Page
  def spa_profile_meta(user, tab:)
    title = "@#{user.username} — #{tab ? t(tab, scope: "profiles.activity_tabs") : (user.name.presence || user.username)}"
    username = user.username
    fediverse_creator = FediverseHandles.for_username(username) if user.fedipub_actor && username.present?
    spa_listing_meta(title).with(fediverse_creator:)
  end
end
