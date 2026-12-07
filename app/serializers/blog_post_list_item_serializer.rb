# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 블로그 관리 목록의 한 줄(초안·발행·휴지통 공통).
class BlogPostListItemSerializer
  include Alba::Resource

  attributes :status, :published_at, :updated_at

  # slug 도입 전 글은 slug가 비어 있다. to_param은 그때 id를 돌려준다.
  attribute :id, &:to_param

  # 초안은 제목이 비어 있거나 공백뿐일 수 있다. SPA가 빈 문자열이면 제목 없음 문구로 대체한다.
  attribute :title do |post|
    post.title.to_s.strip
  end

  # 발행됐고 휴지통에 없는 글만 공개 주소가 있다.
  attribute :permalink do |post|
    next unless post.published? && post.kept?

    Rails.application.routes.url_helpers.user_profile_blog_post_path(username: post.user.username, slug: post)
  end
end
