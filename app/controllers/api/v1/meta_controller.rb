# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# meta 계약: SPA 셸 <head>용 경로별 메타데이터.
class Api::V1::MetaController < Api::V1::BaseController
  include SpaMeta

  skip_before_action :authenticate_user!

  # 라우트 인식·DB 조회 전에 입력 크기를 제한한다. 브라우저 URL 길이의 실용 상한.
  MAX_PATH_LENGTH = 2000
  JSON_LD_CONTEXT = { "@context" => "https://schema.org" }.freeze

  def show
    path = params.require(:path).to_s.split(/[?#]/, 2).first.to_s.sub(%r{/+\z}, "")
    path = "/" if path.empty?
    # canonical에 절대 URL이 섞이지 않도록 "/"로 시작하고 "//"가 없는 경로만 받는다. 길이는 MAX_PATH_LENGTH까지.
    page = spa_meta_for(path) if path.length <= MAX_PATH_LENGTH && path.start_with?("/") && !path.include?("//")
    return render(json: { error: "not_found" }, status: :not_found) unless page

    render json: {
      lang: I18n.locale.to_s,
      title: page.title,
      description: page.description,
      keywords: page.keywords,
      robots: page.robots_noindex ? "noindex, follow" : "index, follow",
      canonical: "#{request.base_url}#{path}",
      og: { type: page.og_type, image: page.og_image }.merge(page.og_article || {}),
      # to_json_struct에는 @context가 없어 단독으로 유효하도록 붙인다(HTML의 to_s 출력과 동일).
      json_ld: [ page.news_article, page.breadcrumbs ].compact.map { |o| JSON_LD_CONTEXT.merge(o.to_json_struct) } + page.extra_json_ld,
      preload_image: page.preload_image&.to_h,
      fediverse_creator: page.fediverse_creator
    }
  end
end
