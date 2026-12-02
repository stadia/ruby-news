# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA로 대체된 기사 경로에 Leptos 셸을 응답한다.
# 셸은 trunk 빌드 산출물(public/spa-assets/index.html)이고, <head>만 서버가 채운다.
class SpaController < ApplicationController
  include SpaMeta
  include WebOnlyFormats

  skip_before_action :authenticate_user!

  class << self
    # 테스트는 fixture 셸을 지정한다(CI Rails job에는 web 빌드 산출물이 없다).
    attr_writer :shell_path

    #: () -> Pathname
    def shell_path
      @shell_path || Rails.public_path.join("spa-assets/index.html")
    end

    #: () -> String
    def shell
      return shell_path.read unless Rails.env.production?

      # 배포 중에는 셸이 바뀌지 않으므로 프로세스당 한 번만 읽는다.
      @shell ||= shell_path.read
    end
  end

  def show
    page = spa_meta_for(request.path)
    raise ActionController::RoutingError, request.path unless page

    assign_spa_meta(page)
    head_html = render_to_string(Views::Spa::Head.new(title: page.title), layout: false)
    html = self.class.shell
      .sub("<!--HEAD-->", head_html)
      .sub(/<html lang="[^"]*"/, %(<html lang="#{I18n.locale}"))
    render html: html.html_safe, layout: false # rubocop:disable Rails/OutputSafety -- 빌드 산출물 + 서버 렌더링 조각
  end
end
