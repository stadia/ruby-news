# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA 프로필 카드, 공개 탭(글·댓글·블로그·부스트) 목록, 본인 전용 탭(좋아요·팔로워·팔로잉).
class Api::V1::UsersController < Api::V1::BaseController
  include Pagy::Method

  FOLLOW_ASSOCIATIONS = { "followers" => :following_followers, "following" => :following_follows }.freeze

  skip_before_action :authenticate_user!, unless: :own_only?

  before_action :set_user
  before_action :require_own_profile, if: :own_only?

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

  # 본인만 볼 수 있는 탭이라 페이지 없이 전체를 낸다. actor가 없으면 빈 목록이다.
  def follows
    direction = params[:direction]
    association = direction == "followers" ? :actor : :target_actor
    actor = @user.fedipub_actor
    scope = actor ? actor.public_send(FOLLOW_ASSOCIATIONS.fetch(direction)) : Fedipub::Following.none
    followings = scope.includes(association => { entity: { avatar_attachment: :blob } }).order(created_at: :desc, id: :desc)
    render json: { items: FollowItemSerializer.new(followings, params: { direction: direction.to_sym }).serializable_hash }
  end

  private

  #: () -> bool
  def own_only?
    return true if action_name == "follows"
    return false unless action_name == "activity"

    ProfileTabs.own_only?(request.path_parameters[:tab])
  end

  def require_own_profile
    return render json: { error: "forbidden" }, status: :forbidden unless current_user == @user

    response.headers["Cache-Control"] = "no-store"
  end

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
