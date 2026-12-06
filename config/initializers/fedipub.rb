require "fediverse/inbox"

Alba.backend = :oj_rails

Fedipub.config_from "fedipub"

Fedipub.configure do |config|
  config.remote_follow_url_method = :new_following_url
end

# NotifyInboxJob이 POST하기 직전에 배달을 건너뛰는 수신처. 건너뛰면 재시도·discard 없이 정상 종료한다.
# - SKIPPED_HOSTS: threads.net inbox가 HTTP 500을 자주 내 TemporaryDeliveryError 재시도가 워커 큐를 채운다.
# - SKIPPED_INBOX_URLS: 반복해서 HTTP 410을 내는 inbox. 문자열이 정확히 같을 때만 건너뛰고
#   같은 호스트의 다른 inbox는 그대로 배달한다(#1166). 원격이 복구되거나 그 actor 팔로우가 정리되면 뺀다.
# 원격 inbox 전달(Fediverse::Notifier.forward_activity)은 이 잡을 거치지 않아 여기서 거르지 않는다.
module SkipBrokenInboxHosts
  SKIPPED_HOSTS = %w[threads.net www.threads.net].freeze
  SKIPPED_INBOX_URLS = %w[https://hl.pkgu.net/@pkgupdt/inbox].freeze

  def perform(activity, inbox_url = nil)
    reason = skip_reason(inbox_url) if inbox_url
    if reason
      Rails.logger.info { "Skipping federated delivery to #{inbox_url} (#{reason})" }
      return
    end
    super
  end

  private

  def skip_reason(inbox_url)
    return "skipped inbox url" if SKIPPED_INBOX_URLS.include?(inbox_url)

    "skipped host" if SKIPPED_HOSTS.include?(URI(inbox_url).host)
  end
end
Rails.application.config.to_prepare do
  Fedipub::NotifyInboxJob.prepend(SkipBrokenInboxHosts)
end
