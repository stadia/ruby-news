# frozen_string_literal: true

# rbs_inline: enabled

require "test_helper"

class SocialDeleteJobTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @article = articles(:ruby_article)
    @article.discard!
    clear_enqueued_jobs
  end

  test "Mastodon 삭제가 실패하면 다시 시도한다" do
    assert_enqueued_with(job: SocialDeleteJob, args: [ @article.id ]) { delete_with { Dry::Monads::Failure(503) } }
  end

  test "Mastodon이 응답하지 않으면 다시 시도한다" do
    assert_enqueued_with(job: SocialDeleteJob, args: [ @article.id ]) { delete_with { raise Faraday::TimeoutError } }
  end

  test "지웠거나 지울 글이 없으면 다시 시도하지 않는다" do
    assert_no_enqueued_jobs(only: SocialDeleteJob) do
      delete_with { Dry::Monads::Success(@article.id) }
      delete_with { Dry::Monads::Failure(:no_social_id) }
    end
  end

  test "재시도를 기다리는 사이 복원된 기사의 글은 지우지 않는다" do
    @article.undiscard!

    delete_with { flunk "복원된 기사의 글을 지우려 했다" }

    assert_no_enqueued_jobs(only: SocialDeleteJob)
  end

  private

  def delete_with(&result)
    service = Object.new
    service.define_singleton_method(:call) { |_article, command:| result.call }
    Rails.env.stub(:production?, true) do
      MastodonService.stub(:new, -> { service }) { SocialDeleteJob.perform_now(@article.id) }
    end
  end
end
