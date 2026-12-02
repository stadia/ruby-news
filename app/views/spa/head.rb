# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA 셸의 <!--HEAD--> 조각. 기존 레이아웃과 같은 meta·JSON-LD를 렌더링한다.
# 컨트롤러가 assign_spa_meta로 채운 ivar를 MetaTags·StructuredData가 읽는다.
class Views::Spa::Head < Views::Base
  include Phlex::Rails::Helpers::ContentFor

  #: (title: String) -> void
  def initialize(title:)
    @title = title
  end

  def view_template
    content_for :title, @title
    render Components::Layout::MetaTags.new(viewport: false)
    render Components::Layout::StructuredData.new
    render Components::Layout::Analytics.new
  end
end
