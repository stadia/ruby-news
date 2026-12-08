# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SPA로 대체된 경로(홈·로그인·가입·OAuth 가입 마무리·OAuth 연동 결과·비밀번호 재설정·확인 메일 재전송·계정 편집·비밀번호 변경·기사 목록·검색·등록·상세·태그·others·피드, 글·블로그 상세, 블로그 관리(/account/blog), 프로필과 탭, 소개·약관·개인정보처리방침)에 Leptos 셸을 응답한다.
# 셸은 trunk 빌드 산출물(public/spa-assets/index.html)이고, <head>만 서버가 채운다.
class SpaController < ApplicationController
  include SpaMeta
  include WebOnlyFormats

  # 기사 등록·피드·블로그 관리·블로그 편집기·계정 편집·비밀번호 셸과 본인 전용 탭(likes·followers·following)만 로그인 전용이다.
  # 비로그인은 Devise가 로그인 화면으로 보내고 돌아올 경로를 저장한다.
  skip_before_action :authenticate_user!, unless: :login_required_page?
  before_action :redirect_to_profile_unless_owner, if: :own_only_tab?
  before_action :authorize_blog_edit, if: :blog_edit_page?
  before_action :redirect_signed_in_user, if: :guest_only_page?
  before_action :require_reset_password_token, if: :password_edit_page?
  before_action :require_oauth_signup_session, if: :oauth_signup_page?
  before_action :remember_return_to, if: :login_page?

  ShellError = Class.new(RuntimeError)
  HEAD_MARKER = "<!--HEAD-->"
  LANG_ATTRIBUTE = /<html lang="[^"]*"/
  # 내용이 고정돼 공개 캐시하는 정적 문서 셸.
  STATIC_DOC_PAGES = %w[about privacy_policy terms].freeze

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

    # 배포마다 덮어쓰는 SPA 런타임 설정(Dockerfile이 config/spa로 교체한다).
    #: () -> Pathname
    def config_path
      Rails.configuration.x.spa_config_path.presence || Rails.public_path.join("spa-assets/config.json")
    end

    # 셸 head에 싣는 설정 JSON. 없거나 깨졌으면 nil이고, SPA가 config.json을 직접 받아 같은 오류 화면을 그린다(#1279).
    #: () -> String?
    def config_json
      return read_config unless Rails.env.production?
      return @config_json if defined?(@config_json)

      @config_json = read_config
    end

    private

    # 설정은 부가 정보라 어떤 읽기·파싱 오류도 셸 응답을 막지 않는다. 운영은 nil도 메모이즈하므로 경고는 한 번 남는다.
    #: () -> String?
    def read_config
      JSON.generate(JSON.parse(config_path.read))
    rescue SystemCallError, JSON::JSONError => e
      Rails.logger.warn("SPA 설정을 읽지 못해 셸에 싣지 않는다(#{config_path}): #{e.class}: #{e.message}")
      nil
    end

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
    if (canonical_url = canonical_blog_post_url)
      return redirect_to canonical_url, status: :moved_permanently
    end

    flash_messages, flash_pending = extract_flash
    if cacheable_spa_page?(search:, flash_pending:)
      cacheable_page!
      # 인증 API가 flash를 쓰며 세션 ID를 갱신(renew)하므로 Cookie 값이 바뀐다.
      # Cookie로 캐시 키를 갈라야 5분 캐시된 공개 셸이 알림을 삼키지 않는다.
      response.headers["Vary"] = [ response.headers["Vary"], "Cookie" ].compact.join(", ")
    end
    assign_spa_meta(page)
    render_spa_shell(page, flash_messages:)
  end

  private

  # 대소문자·NFD로 달라진 블로그 slug는 같은 글을 찾았으므로 표준 URL로 보낸다.
  #: () -> String?
  def canonical_blog_post_url
    return unless params[:spa_page] == "blog_post"

    post = @spa_post_thread&.post
    user_profile_blog_post_url(username: params[:username], slug: post) if post && post.slug != params[:slug]
  end

  # flash는 meta로 SPA에 넘기고(상단 알림), 남겨 두면 엉뚱한 다음 Rails 화면에 뜨므로 지운다.
  # flash가 있던 응답은 공개 캐시하지 않아야(세션도 skip하지 않아야) 삭제가 세션에 반영된다. 추출은 discard보다 먼저 한다.
  #: () -> [Array[SpaFlash::Message], bool]
  def extract_flash
    flash_messages = SpaFlash.messages(flash)
    flash_pending = flash.any?
    flash.discard
    [ flash_messages, flash_pending ]
  end

  # 공개 캐시 대상(홈·검색·정적 문서)의 head는 비로그인 요청끼리 같다(로그인한 요청은 cacheable_page!가 공개 캐시를 건너뛴다).
  # /login·계정 셸은 csrf-token이 실려 캐시하지 않고, 검색이 실패해 ItemList를 뺀 셸도 캐시하지 않는다.
  #: (search: String?, flash_pending: bool) -> bool
  def cacheable_spa_page?(search:, flash_pending:)
    return false if flash_pending || @spa_meta_degraded
    return true if params[:spa_page] == "home" || STATIC_DOC_PAGES.include?(params[:spa_page])
    return false unless params[:spa_page] == "index"

    search.present?
  end

  #: (SpaMeta::Page page, flash_messages: Array[SpaFlash::Message]) -> void
  def render_spa_shell(page, flash_messages:)
    response.headers["Cache-Control"] = "no-store" if login_page? || account_page? || oauth_signup_page?
    head = Views::Spa::Head.new(title: page.title, extra_json_ld: page.extra_json_ld, preload_image: page.preload_image,
                                blog_posting: page.blog_posting, fediverse_creator: page.fediverse_creator, flash_messages:,
                                config_json: self.class.config_json, oauth_providers: (login_oauth_providers if login_page?), csrf: login_page? || account_page?, signed_in: user_signed_in?)
    head_html = render_to_string(head, layout: false)
    html = self.class.shell
      # 블록 형태: 치환 문자열의 \0·\' 같은 백슬래시 시퀀스를 해석하지 않는다.
      .sub(HEAD_MARKER) { head_html }
      .sub(LANG_ATTRIBUTE) { %(<html lang="#{I18n.locale}") }
    render html: html.html_safe, layout: false # rubocop:disable Rails/OutputSafety -- 빌드 산출물 + 서버 렌더링 조각
  end

  #: () -> bool
  def login_page?
    params[:spa_page] == "login"
  end

  # 계정 편집(multipart PATCH)은 쿠키 세션에서 CSRF 토큰이 필요해 셸 head가 csrf meta를 싣는다.
  #: () -> bool
  def account_page?
    %w[account_edit account_password].include?(params[:spa_page])
  end

  #: () -> bool
  def oauth_signup_page?
    params[:spa_page] == "oauth_signup"
  end

  # OmniAuth 콜백이 세션에 남긴 가입 정보가 없으면(뒤로 가기·새 탭·완료 뒤 재방문) 로그인으로 보낸다. 로그인 상태도 연다(옛 컨트롤러와 같다).
  #: () -> void
  def require_oauth_signup_session
    redirect_to new_user_session_path, alert: t("users.oauth_signup.session_missing") unless session[:oauth_signup]
  end

  # 로그인·가입·비밀번호 재설정 요청·새 비밀번호 셸은 로그인 상태면 홈으로 보낸다(Devise require_no_authentication과 같다).
  # 확인 메일 재전송 셸은 로그인 상태도 연다.
  #: () -> bool
  def guest_only_page?
    %w[login signup password_new password_edit].include?(params[:spa_page])
  end

  #: () -> void
  def redirect_signed_in_user
    redirect_to root_url if user_signed_in?
  end

  #: () -> bool
  def password_edit_page?
    params[:spa_page] == "password_edit"
  end

  # 토큰 없는 새 비밀번호 셸은 로그인으로 보낸다(Devise assert_reset_token_passed와 같다).
  #: () -> void
  def require_reset_password_token
    redirect_to new_user_session_path, alert: t("devise.passwords.no_token") if params[:reset_password_token].blank?
  end

  # 로그인 뒤 돌아갈 경로. 같은 출처 경로만 받는다(//·\\·제어문자는 외부 이동이나 헤더 주입으로 쓰일 수 있다).
  # 거부된 return_to가 들어오면 이전 세션에 남은 경로도 비워 낡은 목적지로 이동하지 않게 한다.
  #: () -> void
  def remember_return_to
    return unless params.key?(:return_to)

    target = params[:return_to]
    if target.is_a?(String) && target.start_with?("/") && !target.start_with?("//") && !target.match?(/[[:cntrl:]\\]/)
      store_location_for(:user, target)
    else
      session.delete(:user_return_to)
    end
  end

  # 설정된 OAuth provider만, 로그인 화면이 버튼을 그리는 순서대로 낸다.
  #: () -> Array[Hash[String, String]]
  def login_oauth_providers
    [
      ("google_oauth2" if Configs::GoogleOauth.configured?),
      ("apple" if Configs::AppleOauth.configured?),
      ("github" if Configs::GithubOauth.configured?)
    ].compact.map { |provider| { "provider" => provider, "url" => public_send(:"user_#{provider}_omniauth_authorize_path") } }
  end

  #: () -> bool
  def login_required_page?
    %w[new feed blog_manage blog_new blog_edit account_edit account_password].include?(params[:spa_page]) || own_only_tab?
  end

  #: () -> bool
  def own_only_tab?
    ProfileTabs.own_only?(request.path_parameters[:tab]) && request.path_parameters[:spa_page] == "profile"
  end

  # 남의 본인 전용 탭은 내용 없이 프로필로 돌려보낸다. 없는 사용자는 meta 조회처럼 404다.
  #: () -> void
  def redirect_to_profile_unless_owner
    user = User.find_by!(username: params[:username].to_s)
    redirect_to user_profile_base_path(username: user.username), alert: t("profiles.own_only") unless current_user == user
  end

  #: () -> bool
  def blog_edit_page?
    params[:spa_page] == "blog_edit"
  end

  # 편집기는 본인 글만 연다. 없는 글·휴지통 글은 404, 남의 글은 피드로 돌려보낸다(옛 Rails 편집기 컨트롤러의 owner 검사와 같다).
  #: () -> void
  def authorize_blog_edit
    post = Post.blog.kept.find_by!(slug: BlogSlug.lookup_key(params[:id]))
    redirect_to feed_path, alert: t("posts.blog.forbidden") unless post.user == current_user
  end
end
