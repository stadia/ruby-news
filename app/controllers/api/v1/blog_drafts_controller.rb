# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class Api::V1::BlogDraftsController < Api::V1::BaseController
  def create
    key = BlogDrafts.stash(user: current_user, body: params[:body].to_s)
    if key
      render json: { draft_key: key }, status: :created
    else
      logger.warn("[BlogDrafts#create] draft stash write failed for user=#{current_user.id}")
      render json: { error: "draft_stash_failed", message: I18n.t("posts.blog.draft_stash_failed") }, status: :service_unavailable
    end
  end

  # 보관본을 읽는다(삭제하지 않고 TTL에 맡겨 GET 재시도·새로고침 유실을 막는다). 없거나 만료됐거나 남의 키면 404다.
  def show
    body = BlogDrafts.read(user: current_user, key: params[:key])
    if body.nil?
      logger.warn("[BlogDrafts#show] draft cache miss for user=#{current_user.id}")
      return render json: { error: "not_found" }, status: :not_found
    end

    render json: { body: }
  end
end
