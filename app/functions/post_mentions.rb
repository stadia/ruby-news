# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 답글 본문에 부모 작성자 멘션 링크를 넣는다. 피드 답글(PostsController)과 답글 API(PostReplies)가 쓴다.
module PostMentions
  class << self
    # 본문에 멘션 텍스트가 있으면 그 자리를 링크로 바꾸고, 없으면 앞에 붙인다.
    # 보이는 본문이 없거나, 부모·actor·profile_url이 없거나, 이미 profile_url을 담고 있으면 그대로 둔다.
    #: (body: String?, parent_id: untyped) -> String?
    def with_parent_mention(body:, parent_id:)
      return body if parent_id.blank? || !Post.new(body: body).visible_body?

      parent = Post.includes(:user, :fedipub_actor).find_by(id: parent_id)
      actor = parent&.user&.fedipub_actor || parent&.fedipub_actor
      profile_url = actor&.profile_url
      return body if actor.nil? || profile_url.blank?

      return body if body.to_s.include?(profile_url)

      mention_candidates = [ actor.short_at_address, actor.at_address ].compact.uniq

      mention_candidates.each do |mention_text|
        next unless body.to_s.include?(mention_text)

        return body.to_s.sub(mention_text, mention_link_for(profile_url, mention_text))
      end

      "#{mention_link_for(profile_url, default_mention_text_for(actor))} #{body}".strip
    end

    private

    #: (String profile_url, String? text) -> String
    def mention_link_for(profile_url, text)
      ActionController::Base.helpers.link_to(text, profile_url).to_s
    end

    #: (Fedipub::Actor actor) -> String?
    def default_mention_text_for(actor)
      actor.local? ? actor.short_at_address : actor.at_address
    end
  end
end
