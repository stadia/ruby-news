# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 기사 목록 화면의 사이드바(태그, 최근 블로그 글). Rails 목록 화면의
# Components::TagsSidebar·RecentBlogPostsSidebar와 같은 데이터다.
class Api::V1::SidebarController < Api::V1::BaseController
  skip_before_action :authenticate_user!

  def show
    render json: {
      tags: Tag.for_sidebar.pluck(:name),
      recent_blog_posts: Post.recent_published_blogs.filter_map { |post| blog_post_json(post) }
    }
  end

  private

  # 링크는 백엔드 고유 경로라 SPA가 만들지 않고 계약 필드로 받는다.
  # recent_published_blogs는 작성자를 joins하므로 user가 없는 글은 오지 않는다(가드는 타입용).
  #: (Post) -> Hash[Symbol, untyped]?
  def blog_post_json(post)
    user = post.user
    return unless user

    {
      title: post.title,
      url: user_profile_blog_post_path(username: user.username, slug: post),
      published_at: post.published_at,
      author: {
        name: post.author_name,
        url: user_profile_blog_path(username: user.username),
        avatar_url: user.avatar_url
      }
    }
  end
end
