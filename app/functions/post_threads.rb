# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 글 하나의 스레드 조회와 보기 권한. 글 상세 API와 SPA 셸 메타가 함께 쓴다.
# 짧은 글은 /posts/:slug, 블로그는 /@user/blog/:slug에서 찾는다.
module PostThreads
  # author_address·author_avatar_url가 user의 actor·아바타를 읽는다.
  INCLUDES = [ { user: [ :fedipub_actor, { avatar_attachment: :blob } ] }, :fedipub_actor, :article, :tags, { parent: [ :user, :fedipub_actor ] } ].freeze

  # posts는 root를 포함해 [depth, created_at, id] 순으로 정렬한 스레드다.
  Loaded = Data.define(:post, :root, :posts, :liked_ids, :boosted_ids)

  class << self
    # 없거나 볼 수 없으면 ActiveRecord::RecordNotFound. slug가 비어 있는 옛 글은 id로도 찾는다.
    #: (slug: String, viewer: User?) -> Loaded
    def find_short(slug:, viewer:)
      thread_for(Post.where.not(post_type: :blog).includes(INCLUDES).friendly.find(slug), viewer:)
    end

    # 대소문자·NFD로 달라진 slug도 같은 글을 찾는다(BlogSlug.lookup_key). 표준 slug는 loaded.post.slug다.
    #: (username: String, slug: String, viewer: User?) -> Loaded
    def find_blog(username:, slug:, viewer:)
      user = User.find_by!(username:)
      thread_for(user.posts.blog.includes(INCLUDES).find_by!(slug: BlogSlug.lookup_key(slug)), viewer:)
    end

    # 발행되고 삭제되지 않은 글은 누구나, 본인 초안은 작성자만 본다. 폐기 글은 보이지 않는다.
    #: (Post post, User? viewer) -> bool
    def viewable?(post, viewer)
      return false unless post.kept?

      post.published? || (viewer.present? && post.user_id == viewer.id)
    end

    #: (Post root) -> Array[Post]
    def thread_posts(root)
      # 초안 자식은 작성자에게도 공개 스레드에서 노출하지 않는다.
      ids = [ root.id ] #: Array[Integer]
      queue = [ root.id ] #: Array[Integer]
      while queue.any?
        children = Post.visible.where(parent_id: queue).pluck(:id) #: Array[Integer]
        ids.concat(children)
        queue = children
      end
      Post.kept.where(id: ids).includes(INCLUDES).sort_by { |p| [ p.depth, p.created_at, p.id ] }
    end

    # 이미 찾은 글의 스레드. 글이나 root를 볼 수 없으면 ActiveRecord::RecordNotFound.
    #: (Post post, viewer: User?) -> Loaded
    def thread_for(post, viewer:)
      root = post.root
      raise ActiveRecord::RecordNotFound unless viewable?(post, viewer) && viewable?(root, viewer)

      posts = thread_posts(root)
      ids = posts.map(&:id)
      Loaded.new(
        post:, root:, posts:,
        liked_ids: viewer ? Like.liked_ids_for(liker: viewer, likeable_type: "Post", likeable_ids: ids) : [],
        boosted_ids: viewer ? Boost.boosted_ids_for(booster: viewer, boostable_type: "Post", boostable_ids: ids) : []
      )
    end
  end
end
