# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA 셸의 <!--HEAD--> 조각. 기존 레이아웃과 같은 meta·JSON-LD를 렌더링한다.
# 컨트롤러가 assign_spa_meta로 채운 ivar를 MetaTags·StructuredData가 읽는다.
class Views::Spa::Head < Views::Base
  include Phlex::Rails::Helpers::ContentFor

  #: (title: String, extra_json_ld: Array[Hash[String, untyped]], preload_image: SpaMeta::PreloadImage?) -> void
  def initialize(title:, extra_json_ld:, preload_image:)
    @title = title
    @extra_json_ld = extra_json_ld
    @preload_image = preload_image
  end

  def view_template
    content_for :title, @title
    if (preload = @preload_image)
      link(rel: "preload", as: "image", imagesrcset: preload.srcset, imagesizes: preload.sizes, fetchpriority: "high")
    end
    render Components::Layout::MetaTags.new(viewport: false)
    render Components::Layout::StructuredData.new
    @extra_json_ld.each do |json_ld|
      script(type: "application/ld+json") { raw(safe(ERB::Util.json_escape(JSON.generate(json_ld)))) }
    end
    render Components::Layout::Analytics.new
  end
end
