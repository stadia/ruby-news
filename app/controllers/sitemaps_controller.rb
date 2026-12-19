# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# SitemapBuilder가 Solid Cache에 둔 gzip 사이트맵을 내준다(예전 public/sitemaps 정적 파일 경로 그대로).
class SitemapsController < ApplicationController
  skip_before_action :authenticate_user!

  def show
    body = SitemapBuilder.read("sitemaps/#{params[:locale]}/#{params[:file]}")
    return send_sitemap(body) if body
    return head(:not_found) unless SitemapBuilder.rebuild_needed_for?(params[:locale], params[:file])

    # 캐시가 비었거나(청소·첫 배포) 축출됐으면 다시 만들고, 크롤러에게는 잠시 뒤 다시 오라고 답한다.
    SitemapBuildJob.perform_later
    response.set_header("Retry-After", "600")
    head :service_unavailable
  end

  private

  #: (String body) -> void
  def send_sitemap(body)
    cacheable_page!(max_age: 1.hour)
    send_data body, type: "application/gzip", disposition: "inline"
  end
end
