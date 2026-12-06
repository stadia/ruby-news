# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 인박스가 받은 inReplyTo URL이 이 서버가 내보내거나 서비스하는 글·기사를 가리키는지 가리고,
# 가리키면 그 레코드를 찾는다. Posts::FederationIngest의 reply_target_attributes(수신 파싱)와
# handle_federated_object?(인박스 필터)가 같은 판정을 쓴다.
module Posts::LocalReplyTarget
  extend FunctionLogger

  class << self
    # Exact host match, not substring: a URL merely embedding a local host
    # (ruby-news.dev.attacker.example) must not count as local. The app serves
    # both locale hosts, so Hosts.local_host? is authoritative; the configured
    # routing host is a fallback for envs served elsewhere (test on example.com).
    # 비어 있는 routing host는 부팅 시점에 막는다(config/initializers/routes_default_host.rb).
    # 호출부는 로컬 여부만 구별하므로 bool로 돌려준다. 파싱 불가 URL만 로그를
    # 남기고, 호스트가 없는 URL(상대 경로 등)은 조용히 원격으로 본다.
    #: (String) -> bool
    def local_url?(in_reply_to)
      host = URI.parse(in_reply_to).host
      return false if host.blank?

      # Hosts.local_host? 와 같은 이유로 대소문자 비구분 비교 (호스트명은 DNS 규격상
      # 대소문자를 구분하지 않고 URI.parse 는 입력 대소문자를 보존한다).
      Hosts.local_host?(host) || host.casecmp?(Rails.application.routes.default_url_options[:host].to_s)
    rescue URI::InvalidURIError => e
      # 파싱 불가 URL은 원격으로 처리되지만, 조용히 삼키면 잘못된 발신자를
      # 추적할 수 없다. 로그 문구는 분리 전 메서드 이름을 그대로 둔다(기존 로그 검색 호환).
      logger.warn { "local_reply_target?: unparseable inReplyTo #{in_reply_to.inspect}: #{e.message}" }
      false
    end

    # local_url?가 true인 URL만 넘긴다. URI.parse에 rescue가 없는 것은 호출부가
    # local_url?로 파싱 가능한 로컬 URL만 먼저 거르기 때문이다.
    # Only routes we publish or serve locally may resolve to a local target.
    # The public post/article routes use slugs; fedipub's published routes use IDs.
    # 경로만 보므로 query·fragment는 대상 판정에 끼지 않는다.
    #: (String) -> (Post | Article)?
    def find(in_reply_to)
      path = URI.parse(in_reply_to).path

      case path
      when %r{\A/federation/published/posts/(\d+)/?\z}
        Post.find_by(id: Regexp.last_match(1))
      when %r{\A/federation/published/articles/(\d+)/?\z}
        Article.find_by(id: Regexp.last_match(1))
      when %r{\A/posts/([^/.]+)(?:\.html)?/?\z}
        find_by_slug_or_id(Post, Regexp.last_match(1).to_s)
      when %r{\A/articles/([^/.]+)(?:\.(?:html|md))?/?\z}
        find_by_slug_or_id(Article, Regexp.last_match(1).to_s)
      when %r{\A/@([^/]+)/blog/([^/.]+)/?\z}
        find_blog_post(Regexp.last_match(1).to_s, Regexp.last_match(2).to_s)
      end
    end

    private

    # 우리가 내보내는 블로그 글의 AP url이자 부모 federated_url이 없을 때의
    # inReplyTo 폴백이다(Posts::Federation). 이 url로 오는 답글도 받도록 푼다(#1010).
    # 블로그 상세(Api::V1::UserBlogPostsController)와 같게 작성자로 범위를 좁히고 slug를 lookup_key로 맞춘다.
    # 초안은 연합된 적이 없으므로 대상으로 삼지 않는다. 삭제된 발행 글은 행이
    # 남아 FK상 유효한 대상이므로 기존 답글의 Update도 계속 받는다.
    #: (String, String) -> Post?
    def find_blog_post(escaped_username, escaped_slug)
      username = unescape_identifier(escaped_username)
      slug = unescape_identifier(escaped_slug)
      return unless username && slug

      User.find_by(username:)&.posts&.published_blog&.find_by(slug: BlogSlug.lookup_key(slug))
    end

    #: (singleton(Post) | singleton(Article), String) -> (Post | Article)?
    def find_by_slug_or_id(model, escaped_identifier)
      identifier = unescape_identifier(escaped_identifier)
      return unless identifier

      model.find_by(slug: identifier) || (model.find_by(id: identifier) if identifier.match?(/\A\d+\z/))
    end

    # 퍼센트 디코딩 결과가 잘못된 UTF-8이거나 NUL을 품으면 PG가 쿼리 자체를
    # 거부해(StatementInvalid/ArgumentError) 인박스가 500을 낸다. 그런 식별자는
    # 존재할 수 없으므로 nil을 돌려 대상 없음(404) 경로에 합친다.
    #: (String) -> String?
    def unescape_identifier(escaped_identifier)
      identifier = URI::DEFAULT_PARSER.unescape(escaped_identifier)
      return identifier if identifier.valid_encoding? && !identifier.include?("\0")

      logger.warn { "unescape_identifier: invalid UTF-8 or NUL in identifier #{escaped_identifier.truncate(200).inspect}; treating as missing target" }
      nil
    end
  end
end
