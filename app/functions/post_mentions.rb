# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 답글 본문에 부모 작성자 멘션 링크를 넣는다. 피드 답글(PostsController)과 답글 API(PostReplies)가 쓴다.
module PostMentions
  # 멘션 앞뒤에 올 수 없는 식별자 문자(다른 사용자 주소의 접두사 오매칭을 막는다).
  BOUNDARY_CHARS = "[[:alnum:]_@.-]"

  class << self
    # 본문에 멘션 텍스트가 있으면 텍스트 노드의 완전한 멘션 자리만 링크로 바꾸고, 없으면 앞에 붙인다.
    # 보이는 본문이 없거나, 부모·actor·profile_url이 없거나, 이미 profile_url을 담고 있으면 그대로 둔다.
    #: (body: String?, parent_id: untyped) -> String?
    def with_parent_mention(body:, parent_id:)
      return body if parent_id.blank? || !Post.new(body: body).visible_body?

      parent = Post.includes(:user, :fedipub_actor).find_by(id: parent_id)
      actor = parent&.user&.fedipub_actor || parent&.fedipub_actor
      profile_url = actor&.profile_url
      return body if actor.nil? || profile_url.blank?

      return body if body.to_s.include?(profile_url)

      # 긴 주소(@user@host)를 먼저 검사해 짧은 주소가 앞부분만 자르지 않게 한다.
      mention_candidates = [ actor.at_address, actor.short_at_address ].compact.uniq
      replaced = replace_mention_in_text_nodes(body.to_s, mention_candidates:, profile_url:)
      return replaced if replaced

      "#{mention_link_for(profile_url, default_mention_text_for(actor))} #{body}".strip
    end

    private

    #: (String html, mention_candidates: Array[String], profile_url: String) -> String?
    def replace_mention_in_text_nodes(html, mention_candidates:, profile_url:)
      fragment = Nokogiri::HTML5.fragment(html)
      text_nodes = fragment.xpath(".//text()").reject { |node| node.ancestors("a").any? }

      mention_candidates.each do |mention_text|
        pattern = /(?<!#{BOUNDARY_CHARS})#{Regexp.escape(mention_text)}(?!#{BOUNDARY_CHARS})/
        node = text_nodes.find { |n| n.text.match?(pattern) }
        next unless node

        match = node.text.match(pattern)
        next unless match

        before_node = Nokogiri::XML::Text.new(match.pre_match, fragment.document)
        link_node = Nokogiri::HTML5.fragment(mention_link_for(profile_url, mention_text))
        after_node = Nokogiri::XML::Text.new(match.post_match, fragment.document)
        node.replace(Nokogiri::XML::NodeSet.new(fragment.document, [ before_node, *link_node.children, after_node ]))
        return fragment.to_html
      end

      nil
    end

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
