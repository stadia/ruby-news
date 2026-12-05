# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class Api::V1::UserBlogPostsController < Api::V1::BaseController
  include PostThreadRendering

  skip_before_action :authenticate_user!, only: :show

  # 표기가 다른 slug도 찾고, SPA가 주소를 바꾸도록 표준 slug를 같이 준다.
  def show
    loaded = PostThreads.find_blog(username: params[:username], slug: params[:slug], viewer: current_user)
    render json: thread_json(loaded).merge(canonical_slug: loaded.post.slug)
  end
end
