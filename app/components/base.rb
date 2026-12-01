# typed: true
# frozen_string_literal: true

class Components::Base < Phlex::HTML
  include RubyUI
  # Include any helpers you want to be available across all components
  include Phlex::Rails::Helpers::Routes
  include Phlex::Rails::Helpers::T

  private

  # CDN 직접 URL(Thumbnails.direct_variant_url)을 쓰고, 만들 수 없으면 기본
  # 리다이렉트 라우트로 폴백한다 — 요청 컨텍스트에서 항상 동작하고 지연 처리된다.
  def cdn_variant_url(attachment, variant_name)
    Thumbnails.direct_variant_url(attachment, variant_name) || helpers.url_for(attachment.variant(variant_name))
  end

  def safe_url(url)
    uri = URI.parse(url.to_s)
    %w[http https].include?(uri.scheme) ? url : nil
  rescue URI::InvalidURIError
    nil
  end

  def post_permalink_path(post)
    if post.blog? && post.user
      user_profile_blog_post_path(username: post.user.username, slug: post)
    else
      post_path(post)
    end
  end

  if Rails.env.development?
    def before_template
      comment { "Before #{self.class.name}" }
      super
    end
  end
end
