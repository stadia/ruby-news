# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA 셸의 <!--HEAD--> 조각. 기존 레이아웃과 같은 meta·JSON-LD를 렌더링한다.
# 컨트롤러가 assign_spa_meta로 채운 ivar를 MetaTags·StructuredData가 읽는다.
class Views::Spa::Head < Views::Base
  include Phlex::Rails::Helpers::ContentFor

  #: (title: String, extra_json_ld: Array[Hash[String, untyped]], preload_image: SpaMeta::PreloadImage?, ?blog_posting: SchemaDotOrg::BlogPosting?, ?fediverse_creator: String?, ?flash_messages: Array[SpaFlash::Message], ?config_json: String?) -> void
  def initialize(title:, extra_json_ld:, preload_image:, blog_posting: nil, fediverse_creator: nil, flash_messages: [], config_json: nil)
    @title = title
    @fediverse_creator = fediverse_creator
    @blog_posting = blog_posting
    @extra_json_ld = extra_json_ld
    @preload_image = preload_image
    @flash_messages = flash_messages
    @config_json = config_json
  end

  def view_template
    content_for :title, @title
    if (preload = @preload_image)
      link(rel: "preload", as: "image", imagesrcset: preload.srcset, imagesizes: preload.sizes, fetchpriority: "high")
    end
    # 속성 값은 Phlex가 이스케이프한다. SPA가 읽어 상단 알림으로 그린다.
    meta(name: "spa-flash", content: JSON.generate(@flash_messages.map(&:to_h))) if @flash_messages.any?
    # SPA가 config.json을 따로 받지 않고 바로 그리도록 런타임 설정을 싣는다(#1279).
    meta(name: "spa-config", content: @config_json) if @config_json
    meta(name: "fediverse:creator", content: @fediverse_creator) if @fediverse_creator
    render Components::Layout::MetaTags.new(viewport: false)
    render Components::Layout::StructuredData.new
    # BlogPosting은 셸 전용이다(meta API json_ld에는 없다). 사용자 글 제목이 들어가므로 to_s(개발 환경은 이스케이프 없는 pretty JSON) 대신 json_escape를 거친다.
    json_lds = @blog_posting ? [ { "@context" => "https://schema.org" }.merge(@blog_posting.to_json_struct) ] + @extra_json_ld : @extra_json_ld
    json_lds.each do |json_ld|
      script(type: "application/ld+json") { raw(safe(ERB::Util.json_escape(JSON.generate(json_ld)))) }
    end
    render Components::Layout::Analytics.new
  end
end
