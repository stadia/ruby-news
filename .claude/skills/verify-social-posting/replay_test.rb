# frozen_string_literal: true
# rbs_inline: enabled

require "test_helper"

# SocialPosting.tla의 경로를 진짜 SocialPostJob·SocialDeleteJob에 그대로 돌린다.
# "발견" 테스트는 지금 코드의 결함을 고정한다. 결함을 고치면 실패하는 것이 맞고, 그때 기대값을 뒤집는다.
class SocialPostingReplayTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  Response = Data.define(:status, :body)
  WorkerKilled = Class.new(Exception) # rubocop:disable Lint/InheritException -- 앱의 rescue에 잡히면 안 된다

  class DyingResponse
    def status = 200
    def body = raise(WorkerKilled)
  end

  class FakeMastodon
    attr_reader :live, :delete_requests
    attr_accessor :after_post, :delete_status

    def initialize
      @live = []
      @posted = 0
      @delete_requests = 0
      @delete_status = 200
    end

    def post(_text)
      @posted += 1
      id = @posted.to_s
      @live << id
      hook, @after_post = @after_post, nil
      hook&.call || Response.new(200, { "id" => id })
    end

    def delete(id)
      @delete_requests += 1
      @live.delete(id) if @delete_status == 200
      Response.new(@delete_status, {})
    end
  end

  setup do
    @article = articles(:ruby_article)
    @article.update!(mastodon_id: nil, is_posted: false)
    Article.where.not(id: @article.id).update_all(is_posted: true)
    @mastodon = FakeMastodon.new
  end

  test "평상시: 여러 번 돌아도 한 번만 올리고, 폐기하면 지운다" do
    2.times { run_post_job }

    assert_equal 1, @mastodon.live.size
    discard_article
    run_delete_job

    assert_empty @mastodon.live
    run_post_job

    assert_empty @mastodon.live
  end

  test "평상시: 글 id를 저장한 뒤 죽으면 다음 실행이 다시 올리지 않는다" do
    SlackNotifier.stub(:notify, ->(_) { raise WorkerKilled }) do
      assert_raises(WorkerKilled) { run_post_job }
    end
    run_post_job

    assert_equal 1, @mastodon.live.size
  end

  test "평상시: 폐기된 기사는 올리지 않는다" do
    discard_article
    run_delete_job
    run_post_job

    assert_empty @mastodon.live
  end

  test "발견 lost_response: 응답을 못 받으면 다음 cron이 또 올린다" do
    @mastodon.after_post = -> { raise Faraday::TimeoutError }
    assert_raises(Faraday::TimeoutError) { run_post_job }
    run_post_job

    assert_equal 2, @mastodon.live.size
  end

  test "발견 crash_before_save: 글 id 저장 전에 죽으면 다음 실행이 또 올린다" do
    @mastodon.after_post = -> { DyingResponse.new }
    assert_raises(WorkerKilled) { run_post_job }
    run_post_job

    assert_equal 2, @mastodon.live.size
  end

  test "발견 overlap: 두 실행이 겹치면 둘 다 올린다" do
    @mastodon.after_post = -> { run_post_job }
    run_post_job

    assert_equal 2, @mastodon.live.size
  end

  test "발견 discard_during_run: 게시 도중 폐기하면 글이 남는다" do
    @mastodon.after_post = lambda {
      discard_article
      run_delete_job
      nil
    }
    run_post_job

    assert_predicate @article.reload, :discarded?
    assert_equal 1, @mastodon.live.size
  end

  test "발견 delete_fails: 삭제 요청이 실패하면 재시도 없이 글이 남는다" do
    run_post_job
    discard_article
    @mastodon.delete_status = 503
    assert_no_enqueued_jobs(only: SocialDeleteJob) { run_delete_job }

    assert_equal 1, @mastodon.delete_requests
    assert_equal 1, @mastodon.live.size
  end

  private

  def run_post_job
    job = SocialPostJob.new
    job.define_singleton_method(:sleep) { |_seconds| nil }
    in_production { job.perform(nil, 1.day.ago) }
    nil
  end

  def discard_article
    assert_enqueued_with(job: SocialDeleteJob, args: [ @article.id ]) { Article.find(@article.id).discard! }
  end

  def run_delete_job
    in_production { SocialDeleteJob.perform_now(@article.id) }
    nil
  end

  # 작업이 production에서만 돌므로 환경과 외부 클라이언트만 바꾼다. 겹친 실행은 바깥 stub을 그대로 쓴다.
  def in_production(&block)
    return yield if @in_production

    @in_production = true
    config = Struct.new(:site, :access_token).new("https://mastodon.invalid", "token")
    Rails.env.stub(:production?, true) do
      Preference.stub(:get_object, config) { MastodonClient.stub(:new, @mastodon, &block) }
    end
  ensure
    @in_production = false if config
  end
end
