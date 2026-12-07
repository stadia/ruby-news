# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 블로그 편집기에 넣을 글 한 건.
class BlogPostEditorSerializer
  include Alba::Resource

  attributes :status

  # slug 도입 전 글은 slug가 비어 있다. to_param은 그때 id를 돌려준다.
  attribute :id, &:to_param

  attribute :title do |post|
    post.title.to_s
  end

  # 에디터가 읽는 모양(이미지 figure -> lexxy 첨부)으로 바꾼다.
  attribute :body do |post|
    BlogBody.editor_value(post.body)
  end

  attribute :tag_list do |post|
    post.tag_list.to_a
  end

  attribute :permalink do |post|
    BlogPostEditorSerializer.permalink(post)
  end

  class << self
    # 초안도 같은 경로다(블로그 상세는 본인 초안을 보여 준다). 발행 뒤 slug가 바뀌므로 호출 시점 기준이다.
    #: (untyped) -> String
    def permalink(post)
      Rails.application.routes.url_helpers.user_profile_blog_post_path(username: post.user.username, slug: post)
    end
  end
end
