# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# ActivityPub FEP-044f 인용 요청(QuoteRequest) 정책.
# 공개 게시물(quote_approvable? == true)은 Fediverse::Collection::PUBLIC 자동 승인을 광고하고,
# 인용 요청 수신 시 ApprovalStamp와 Accept를 발송한다.
# 비공개·초안·폐기 상태이거나 인용 대상 URL(instrument)이 비어 있으면 Reject를 발송해
# 상대 서버에 요청이 대기 상태로 남지 않게 한다.
module FedipubQuoteApprovable
  extend ActiveSupport::Concern
  include Fedipub::Concerns::HasInteractionPolicy

  included do
    automatically_approve_quotes_from ->(record) {
      Fediverse::Collection::PUBLIC if record.quote_approvable?
    }
  end

  #: (Fedipub::Activity request) -> void
  def on_new_quote_request(request)
    return if fedipub_actor.blank?

    if quote_approvable? && quote_instrument_url(request).present?
      request.accept_quote_request!
    else
      request.reject_quote_request!
    end
  end

  private

  #: (Fedipub::Activity request) -> String?
  def quote_instrument_url(request)
    instrument = request.instrument
    raw = instrument.is_a?(Hash) ? (instrument["id"] || instrument[:id]) : instrument
    raw.presence&.to_s
  end
end
