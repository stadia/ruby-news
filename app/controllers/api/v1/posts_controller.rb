# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class Api::V1::PostsController < Api::V1::BaseController
  include PostThreadRendering

  skip_before_action :authenticate_user!, only: :show

  # params[:id]는 slug다. 블로그 글은 404(블로그 경로가 따로 있다).
  def show
    render json: thread_json(PostThreads.find_short(slug: params[:id], viewer: current_user))
  end
end
