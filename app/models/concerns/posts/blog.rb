# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# Blog-specific behavior for Post: publishing, draft/published predicates,
# summary generation, and draft content validation.
#
# The post_type/status enums and blog scopes remain on Post itself,
# since they are referenced as class methods elsewhere.
module Posts
  module Blog
    extend ActiveSupport::Concern

    BLOG_SUMMARY_LENGTH = 280
    HANGUL_REGEX = /\p{Hangul}/

    included do
      validate :validate_blog_draft_content
    end

    #: () -> void
    def publish!
      self.published_at ||= Time.current
      self.status = :published
      # 상위 트랜잭션에서도 unique 위반 뒤 복구할 수 있도록 savepoint를 만든다.
      Post.transaction(requires_new: true) { save! }
    rescue ActiveRecord::RecordNotUnique => error
      raise unless error.message.include?('"index_posts_on_slug"')

      self.slug = nil
      Post.transaction(requires_new: true) { save! }
    end

    #: () -> bool
    def draft_blog?
      blog? && draft?
    end

    #: () -> bool
    def published_blog?
      blog? && published?
    end

    # 한글이 포함돼 있고 일본어 가나가 없는 블로그 글인지 판정한다.
    # .jp(ja)에서는 한국어 전용 블로그 글에 noindex, follow와 ko-KR 언어 표기를 적용한다.
    #: () -> bool
    def korean_only_blog?
      return false unless blog?

      text = "#{title} #{blog_plain_text}"
      text.match?(HANGUL_REGEX) && !text.match?(Articles::Searchable::JAPANESE_KANA_REGEX)
    end

    #: () -> String
    def blog_summary
      blog_plain_text.truncate(BLOG_SUMMARY_LENGTH)
    end

    # 태그를 벗긴 본문. 블록 경계는 공백으로 바꿔 문단이 붙지 않게 한다.
    #: () -> String
    def blog_plain_text
      spaced = body.to_s.gsub(%r{</?(?:br|p|div|h[1-6]|ul|ol|li|blockquote|pre|tr|td|th|figure|figcaption)\b[^>]*>}i, " ")
      Rails::Html::FullSanitizer.new.sanitize(spaced).squish
    end

    private

    # HtmlSanitizable#sanitize_body(before_save)를 장문에 한해 BlogBody 규칙으로 바꾼다.
    # Post가 HtmlSanitizable 다음에 이 모듈을 include하므로 이 정의가 먼저 잡힌다.
    #: () -> void
    def sanitize_body
      return super unless blog?

      self.body = BlogBody.sanitize(body)
    end

    #: () -> void
    def validate_blog_draft_content
      return unless draft_blog?
      return if title.present? || body.present?

      errors.add(:base, I18n.t("posts.blog.errors.blank_draft"))
    end
  end
end
