# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA로 대체된 경로(홈·기사 목록·검색·등록·상세·태그·others, 글·블로그 상세, 프로필 공개 탭)에 Leptos 셸을 응답한다.
# 셸은 trunk 빌드 산출물(public/spa-assets/index.html)이고, <head>만 서버가 채운다.
class SpaController < ApplicationController
  include SpaMeta
  include WebOnlyFormats

  # 기사 등록 셸만 로그인 전용이다. 비로그인은 Devise가 로그인 화면으로 보내고 돌아올 경로를 저장한다.
  skip_before_action :authenticate_user!, unless: :intake_page?

  ShellError = Class.new(RuntimeError)
  HEAD_MARKER = "<!--HEAD-->"
  LANG_ATTRIBUTE = /<html lang="[^"]*"/

  class << self
    # 테스트는 config.x.spa_shell_path로 fixture 셸을 쓴다(CI Rails job에는 web 빌드 산출물이 없다).
    # 미설정 키는 nil이 아니라 빈 OrderedOptions(truthy)라 presence로 걸러야 기본 경로로 떨어진다.
    #: () -> Pathname
    def shell_path
      Rails.configuration.x.spa_shell_path.presence || Rails.public_path.join("spa-assets/index.html")
    end

    #: () -> String
    def shell
      return read_shell unless Rails.env.production?

      # 배포 중에는 셸이 바뀌지 않으므로 프로세스당 한 번만 읽는다.
      @shell ||= read_shell
    end

    private

    #: () -> String
    def read_shell
      path = shell_path
      html = path.read
      raise ShellError, "SPA 셸에 #{HEAD_MARKER} 마커가 없다(#{path})" unless html.include?(HEAD_MARKER)
      raise ShellError, "SPA 셸에 <html lang=…> 속성이 없어 locale을 넣을 수 없다(#{path})" unless html.match?(LANG_ATTRIBUTE)

      html
    rescue Errno::ENOENT
      raise ShellError, "SPA 셸이 없다(#{path}): web/에서 trunk build 후 dist를 public/spa-assets로 복사한다"
    end
  end

  def show
    search = Articles::SearchTerm.normalize(params[:search])
    page = spa_meta_for(request.path, search:, page: params[:page])
    raise ActionController::RoutingError, request.path unless page
    # 대소문자·NFD로 달라진 블로그 slug는 같은 글을 찾았으므로 표준 URL로 보낸다.
    if params[:spa_page] == "blog_post" && (post = @spa_post_thread&.post) && post.slug != params[:slug]
      return redirect_to user_profile_blog_post_url(username: params[:username], slug: post), status: :moved_permanently
    end

    # flash는 meta로 SPA에 넘기고(상단 알림), 남겨 두면 엉뚱한 다음 Rails 화면에 뜨므로 지운다.
    # flash가 있던 응답은 공개 캐시하지 않아야(세션도 skip하지 않아야) 삭제가 세션에 반영된다. 추출은 discard보다 먼저 한다.
    flash_messages = SpaFlash.messages(flash)
    flash_pending = flash.any?
    flash.discard
    # head 내용은 사용자와 무관하다. 응답마다 조회를 도는 홈과 검색 셸만 캐시한다. 검색이 실패해 ItemList를 뺀 셸은 캐시하지 않는다.
    cacheable_page! if !flash_pending && !@spa_meta_degraded && (params[:spa_page] == "home" || (params[:spa_page] == "index" && search))
    assign_spa_meta(page)
    head = Views::Spa::Head.new(title: page.title, extra_json_ld: page.extra_json_ld, preload_image: page.preload_image,
                                blog_posting: page.blog_posting, fediverse_creator: page.fediverse_creator, flash_messages:)
    head_html = render_to_string(head, layout: false)
    html = self.class.shell
      # 블록 형태: 치환 문자열의 \0·\' 같은 백슬래시 시퀀스를 해석하지 않는다.
      .sub(HEAD_MARKER) { head_html }
      .sub(LANG_ATTRIBUTE) { %(<html lang="#{I18n.locale}") }
    render html: html.html_safe, layout: false # rubocop:disable Rails/OutputSafety -- 빌드 산출물 + 서버 렌더링 조각
  end

  private

  #: () -> bool
  def intake_page?
    params[:spa_page] == "new"
  end
end
