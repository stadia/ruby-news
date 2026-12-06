# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA 프로필 카드와 공개 탭(글·댓글·블로그·부스트) 목록.
class Api::V1::UsersController < Api::V1::BaseController
  include Pagy::Method

  skip_before_action :authenticate_user!

  before_action :set_user

  def show
    render json: { user: ProfileSerializer.new(@user, params: { viewer: current_user }).serializable_hash }
  end

  def activity
    result = ProfileActivity.page(user: @user, tab: params[:tab].to_sym, viewer: current_user,
                                  pagy: ->(rel) { pagy(:offset, rel) })
    render json: {
      items: result.items.map { |item| item_json(item, result) },
      page: result.pagy.page,
      pages: result.pagy.pages,
      count: result.pagy.count
    }
  end

  private

  def set_user
    @user = User.find_by!(username: params[:username])
  end

  #: (Article | Post, ProfileActivity::Page) -> Hash[Symbol, untyped]
  def item_json(item, result)
    case item
    when Article
      ids = { liked_ids: result.liked_ids["Article"], boosted_ids: result.boosted_ids["Article"] }
      { kind: "article", article: ArticleSerializer.new(item, params: ids).serializable_hash }
    when Post
      ids = { liked_ids: result.liked_ids["Post"], boosted_ids: result.boosted_ids["Post"], viewer: current_user }
      { kind: "post", post: PostSerializer.new(item, params: ids).serializable_hash }
    else
      T.absurd(item)
    end
  end
end
