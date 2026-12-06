require "fediverse/inbox"

Alba.backend = :oj_rails

Fedipub.config_from "fedipub"

Fedipub.configure do |config|
  config.remote_follow_url_method = :new_following_url
end

# threads.net의 ActivityPub inbox는 빈번하게 HTTP 500을 반환하므로 배달을 스킵한다.
# Why: TemporaryDeliveryError가 누적되며 워커 큐를 채우고 알림이 시끄러워짐.
# SKIPPED_INBOX_URLS는 반복해서 HTTP 410을 내는 inbox로, 문자열이 정확히 같을 때만 건너뛴다(#1166).
# 같은 호스트의 다른 inbox는 그대로 배달한다.
module SkipBrokenInboxHosts
  SKIPPED_HOSTS = %w[threads.net www.threads.net].freeze
  SKIPPED_INBOX_URLS = %w[https://hl.pkgu.net/@pkgupdt/inbox].freeze

  def perform(activity, inbox_url = nil)
    if inbox_url && (SKIPPED_INBOX_URLS.include?(inbox_url) || SKIPPED_HOSTS.include?(URI(inbox_url).host))
      Rails.logger.info { "Skipping federated delivery to #{inbox_url}" }
      return
    end
    super
  end
end
Rails.application.config.to_prepare do
  Fedipub::NotifyInboxJob.prepend(SkipBrokenInboxHosts)
end
