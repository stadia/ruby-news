# frozen_string_literal: true

require "rails_helper"

# 사이트맵은 worker가 Solid Cache(PostgreSQL)에 저장하고 web이 컨트롤러로 내준다.
# 운영 파드가 PVC의 public/sitemaps를 공유하지 않아도 되게 한다.
RSpec.describe "사이트맵", type: :request do
  include ActiveJob::TestHelper

  around do |example|
    original = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    example.run
  ensure
    Rails.cache = original
  end

  it "캐시에 저장된 gzip 사이트맵을 Set-Cookie 없이 그대로 내준다" do
    body = ActiveSupport::Gzip.compress("<urlset/>")
    allow(SitemapBuilder).to receive(:read).with("sitemaps/ja/sitemap1.xml.gz").and_return(body)

    get "/sitemaps/ja/sitemap1.xml.gz"

    expect(response).to have_http_status(:ok)
    expect(response.media_type).to eq("application/gzip")
    expect(response.body.b).to eq(body.b)
    expect(response.headers["Cache-Control"]).to include("public")
    expect(response.headers["Set-Cookie"]).to be_nil
  end

  it "인덱스가 없으면 다시 생성하도록 작업을 넣고 잠시 뒤 다시 오라고 답한다" do
    expect { get "/sitemaps/ko/sitemap.xml.gz" }.to have_enqueued_job(SitemapBuildJob)

    expect(response).to have_http_status(:service_unavailable)
    expect(response.headers["Retry-After"]).to be_present
  end

  it "인덱스가 가리키는 자식 사이트맵만 캐시에서 사라졌으면 다시 생성하도록 작업을 넣고 503으로 답한다" do
    index_xml = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <sitemapindex xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
        <sitemap><loc>https://ruby-news.dev/sitemaps/ko/sitemap1.xml.gz</loc></sitemap>
      </sitemapindex>
    XML
    Rails.cache.write(SitemapBuilder.cache_key("sitemaps/ko/sitemap.xml.gz"), ActiveSupport::Gzip.compress(index_xml))

    expect { get "/sitemaps/ko/sitemap1.xml.gz" }.to have_enqueued_job(SitemapBuildJob)

    expect(response).to have_http_status(:service_unavailable)
    expect(response.headers["Retry-After"]).to be_present
  end

  it "인덱스에 없는 자식 사이트맵은 다시 생성하지 않고 404로 답한다" do
    index_xml = <<~XML
      <?xml version="1.0" encoding="UTF-8"?>
      <sitemapindex xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
        <sitemap><loc>https://ruby-news.dev/sitemaps/ko/sitemap1.xml.gz</loc></sitemap>
      </sitemapindex>
    XML
    Rails.cache.write(SitemapBuilder.cache_key("sitemaps/ko/sitemap.xml.gz"), ActiveSupport::Gzip.compress(index_xml))

    expect { get "/sitemaps/ko/sitemap9.xml.gz" }.not_to have_enqueued_job(SitemapBuildJob)

    expect(response).to have_http_status(:not_found)
  end

  it "캐시가 완전히 비어 있는 상태에서 자식 사이트맵이 요청되면 재빌드 작업을 넣고 503으로 답한다" do
    expect { get "/sitemaps/ko/sitemap1.xml.gz" }.to have_enqueued_job(SitemapBuildJob)

    expect(response).to have_http_status(:service_unavailable)
    expect(response.headers["Retry-After"]).to be_present
  end

  it "지원하지 않는 로케일이나 파일 이름은 라우트 제약에서 거른다" do
    expect(Rails.application.routes.recognize_path("/sitemaps/ko/sitemap1.xml.gz", method: :get))
      .to include(controller: "sitemaps", action: "show", locale: "ko", file: "sitemap1.xml.gz")

    expect { Rails.application.routes.recognize_path("/sitemaps/en/sitemap.xml.gz", method: :get) }
      .to raise_error(ActionController::RoutingError)
    expect { Rails.application.routes.recognize_path("/sitemaps/ko/secrets.xml.gz", method: :get) }
      .to raise_error(ActionController::RoutingError)
  end
end
