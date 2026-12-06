# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 프로필 탭 목록(글·댓글·블로그·부스트·좋아요)과 보는 사람 기준 liked/boosted id.
module ProfileActivity
  # liked_ids/boosted_ids: { "Post" => [id], "Article" => [id] }
  Page = Data.define(:items, :pagy, :liked_ids, :boosted_ids)

  class << self
    #: (user: User, tab: Symbol, viewer: User?, pagy: ^(ActiveRecord::Relation) -> [Pagy::Offset, Array[untyped]]) -> Page
    def page(user:, tab:, viewer:, pagy:)
      pagy_result, records = pagy.call(scope(user, tab))
      items = case tab
      when :boosts then resolve(records.map { |boost| [ boost.boostable_type, boost.boostable_id ] })
      when :likes then resolve(records.map { |like| [ like.likeable_type, like.likeable_id ] })
      else records.to_a
      end
      Page.new(items:, pagy: pagy_result, liked_ids: liked_ids(viewer, items), boosted_ids: boosted_ids(viewer, items))
    end

    # 폐기된 기사와 Post.visible이 아닌 글은 거른다. 순서는 type_id_pairs를 따른다.
    #: (Array[[String, Integer]]) -> Array[Article | Post]
    def resolve(type_id_pairs)
      return [] if type_id_pairs.blank?

      ids = type_id_pairs.group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
      found = {
        "Article" => Article.kept.where(id: ids["Article"]).includes(:user, :site, :tags).index_by(&:id),
        "Post" => Post.visible.where(id: ids["Post"]).includes(PostThreads::INCLUDES).index_by(&:id)
      }
      type_id_pairs.filter_map { |type, id| found[type]&.[](id) }
    end

    private

    #: (User, Symbol) -> ActiveRecord::Relation
    def scope(user, tab)
      case tab
      when :posts then user.posts.standalone.visible.includes(PostThreads::INCLUDES).order(created_at: :desc, id: :desc)
      when :comments then user.posts.comments.kept.includes(PostThreads::INCLUDES).order(created_at: :desc, id: :desc)
      when :blog then user.posts.published_blog.kept.includes(PostThreads::INCLUDES).order(published_at: :desc, id: :desc)
      when :boosts then Boost.for_actor(user.fedipub_actor)
      when :likes then Like.for_actor(user.fedipub_actor)
      else raise ArgumentError, "Unknown tab: #{tab}"
      end
    end

    #: (User?, Array[Article | Post]) -> Hash[String, Array[Integer]]
    def liked_ids(viewer, items)
      ids_by_type(items) { |type, ids| Like.liked_ids_for(liker: viewer, likeable_type: type, likeable_ids: ids) }
    end

    #: (User?, Array[Article | Post]) -> Hash[String, Array[Integer]]
    def boosted_ids(viewer, items)
      ids_by_type(items) { |type, ids| Boost.boosted_ids_for(booster: viewer, boostable_type: type, boostable_ids: ids) }
    end

    #: (Array[Article | Post]) { (String, Array[Integer]) -> Array[Integer] } -> Hash[String, Array[Integer]]
    def ids_by_type(items, &lookup)
      %w[Post Article].index_with { |type| lookup.call(type, items.select { |item| item.class.name == type }.map(&:id)) }
    end
  end
end
