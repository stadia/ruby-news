# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 사이트맵을 다시 만들어 캐시에 둔다. 정기 실행과, 캐시에 인덱스가 없을 때 요청이 넣는 재생성이 함께 쓴다.
# 크롤러가 몰려 여러 번 넣어도 한 번만 돈다.
class SitemapBuildJob < ApplicationJob
  limits_concurrency key: "sitemap_build", duration: 30.minutes, on_conflict: :discard

  #: () -> void
  def perform
    SitemapBuilder.build
  end
end
