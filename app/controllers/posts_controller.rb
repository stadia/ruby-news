# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class PostsController < ApplicationController
  include RateLimiting

  before_action :authenticate_user!, only: [ :create ]
  # 인증 뒤에 포맷을 본다. 위 `before_action`이 전역 `authenticate_user!`를
  # 다시 등록해 체인 끝으로 옮기므로, concern을 먼저 include하면 미인증 JSON
  # 요청이 401 대신 406을 받는다.
  include WebOnlyFormats
  rate_limit to: 20, within: 1.hour, by: :rate_limit_key, with: :render_rate_limit_error, unless: :rate_limit_exempt?, only: :create

  def create
    @post = current_user.posts.build(post_params)
    @post.post_type = :short
    @post.status = :published
    @post.published_at ||= Time.current

    @post.body = PostMentions.with_parent_mention(body: @post.body, parent_id: @post.parent_id)

    respond_to do |format|
      if @post.save
        format.turbo_stream { render Views::Posts::CreateTurboStream.new(post: @post) }
        format.html { redirect_to feed_path }
      else
        format.turbo_stream { render Views::Posts::CreateTurboStream.new(post: @post), status: :unprocessable_entity }
        format.html { redirect_to feed_path, alert: "포스트 작성에 실패했습니다." }
      end
    end
  end

  private

  def post_params
    params.expect(post: [ :body, :parent_id, :tag_list ])
  end
end
