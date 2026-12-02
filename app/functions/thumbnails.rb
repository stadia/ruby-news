# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# 섬네일 변형의 CDN 직접 URL. HTML 컴포넌트(Components::Base)와 API serializer가 함께 쓴다.
module Thumbnails
  class << self
    # 처리된 변형의 .url 은 public R2 서비스에서 직접 CDN URL을 주므로 리다이렉트
    # 왕복을 없앤다. 단 변형이 아직 처리되지 않았으면 .url 이 실제 파일이 없는 URL을
    # 반환해 브라우저가 404를 받으므로, 먼저 processed 로 존재를 보장한다 —
    # track_variants=true 라 이는 변형 레코드 DB 조회이고(R2 HEAD 아님), 잡이 미리
    # 처리해 뒀다면 조회만, 아니면 동기 변환+업로드 후 직접 URL을 얻는다.
    # public URL을 만들 수 없는 서비스(dev/test의 Disk는 url_options 필요)면 nil을
    # 돌려주고, 호출부가 리다이렉트 라우트로 폴백한다.
    #: (untyped attachment, Symbol variant_name) -> String?
    def direct_variant_url(attachment, variant_name)
      attachment.variant(variant_name).processed.url.presence
    rescue StandardError => e
      # dev/test의 Disk 서비스는 url_options 미설정으로 예상된 실패라 조용히
      # 폴백한다. 그 외(프로덕션의 R2 인증 실패·변형 오류 등)는 사이트 전역 LCP
      # 회귀 신호이므로 삼키지 않고 로깅한다("no silent failures").
      unless Rails.env.local?
        Rails.logger.error("cdn_variant_url failed (#{variant_name}): #{e.class} - #{e.message}")
      end
      nil
    end

    # 요청 컨텍스트(url_options) 없이 쓸 수 있는 URL. CDN 직접 URL이 없으면 같은 출처의
    # 변형 리다이렉트 경로로 폴백한다. 변형 불가능한 첨부는 원본을 쓴다.
    #: (untyped attachment, Symbol variant_name) -> String
    def variant_url(attachment, variant_name)
      helpers = Rails.application.routes.url_helpers
      return helpers.rails_blob_path(attachment, only_path: true) unless attachment.blob.variable?

      direct_variant_url(attachment, variant_name) ||
        helpers.rails_representation_path(attachment.variant(variant_name), only_path: true)
    end
  end
end
