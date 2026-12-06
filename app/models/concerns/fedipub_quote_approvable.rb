# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# ActivityPub FEP-044f 인용 요청(QuoteRequest) 정책.
# 공개 게시물(quote_approvable? == true)은 Fediverse::Collection::PUBLIC 자동 승인을 광고하고,
# 인용 요청 수신 시 ApprovalStamp와 Accept를 발송한다.
# 비공개·초안·폐기 상태이거나 instrument가 요청자 출처의 http(s) URL이 아니면 Reject를 발송해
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
    if fedipub_actor.blank?
      Rails.logger.warn { "FedipubQuoteApprovable: skipping quote request #{request.id} for #{self.class.name}##{id} (missing fedipub_actor)" }
      return
    end

    if quote_approvable? && valid_quote_instrument?(request)
      request.accept_quote_request!
    else
      request.reject_quote_request!
    end
  end

  private

  # QuoteRequestHandler가 payload를 deep_stringify_keys로 정규화해 저장하므로
  # Hash instrument는 문자열 키 "id"만 확인한다.
  #: (Fedipub::Activity request) -> bool
  def valid_quote_instrument?(request)
    instrument = request.instrument
    raw = instrument.is_a?(Hash) ? instrument["id"] : instrument
    return false unless raw.is_a?(String) && raw.present?

    instrument_uri = URI.parse(raw)
    instrument_host = instrument_uri.host
    return false unless %w[http https].include?(instrument_uri.scheme) && instrument_host.present?

    actor_host = URI.parse(request.actor&.federated_url.to_s).host
    return false if actor_host.blank?

    instrument_host.casecmp?(actor_host)
  rescue URI::InvalidURIError
    false
  end
end
