# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class SocialDeleteJob < ApplicationJob
  queue_as :default

  DeletionFailed = Class.new(StandardError)

  # 폐기는 한 번뿐이라 여기서 포기하면 글이 계속 남는다. 10번이면 4시간 남짓 다시 시도한다.
  retry_on DeletionFailed, Faraday::Error, wait: :polynomially_longer, attempts: 10

  # 폐기 커밋 전에 돌면 아직 폐기되지 않은 기사로 보고 끝나 글이 남는다.
  self.enqueue_after_transaction_commit = true

  #: (Integer id) -> void
  def perform(id)
    return unless Rails.env.production?

    article = Article.discarded.find_by(id: id)
    return if article.nil?

    begin
      TwitterService.new.call(article, command: :delete)
    ensure
      # Twitter가 어떤 예외를 내도 Mastodon 글은 이번 시도에서 지운다. 그 예외는 그대로 재시도나 실패로 남는다.
      delete_from_mastodon(article.reload)
    end
  end

  private

  #: (Article article) -> void
  def delete_from_mastodon(article)
    result = MastodonService.new.call(article, command: :delete)
    return if result.success? || %i[no_social_id not_discarded].include?(result.failure)

    raise DeletionFailed, "Mastodon delete failed for article id: #{article.id} - #{result.failure}"
  end
end
