# frozen_string_literal: true
# rbs_inline: enabled

require "test_helper"

# SocialPosting.tla의 경로를 진짜 SocialPostJob·SocialDeleteJob에 그대로 돌린다.
# "남은 결함" 테스트는 지금 코드의 결함을 고정한다. 결함을 고치면 실패하는 것이 맞고, 그때 기대값을 뒤집는다.
class SocialPostingReplayTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  Response = Data.define(:status, :body)
  WorkerKilled = Class.new(Exception) # rubocop:disable Lint/InheritException -- 앱의 rescue에 잡히면 안 된다

  class DyingResponse
    def status = 200
    def body = raise(WorkerKilled)
  end

  # Idempotency-Key가 같으면 처음 글을 돌려주고, 없는 글을 지우면 404를 돌려준다.
  class FakeMastodon
    attr_reader :live
    attr_accessor :after_post, :delete_status

    def initialize
      @live = []
      @keys = {}
      @posted = 0
    end

    def post(_text, idempotency_key:)
      id = @keys[idempotency_key] ||= (@posted += 1).to_s.tap { |new_id| @live << new_id }
      hook, @after_post = @after_post, nil
      hook&.call || Response.new(200, { "id" => id })
    end

    def delete(id)
      return Response.new(@delete_status, {}) if @delete_status

      Response.new(@live.delete(id) ? 200 : 404, {})
    end

    def forget_keys = @keys.clear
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

  test "lost_response: 응답을 못 받아도 다음 cron이 같은 글의 id를 받아 저장한다" do
    lose_response

    run_post_job

    assert_equal [ @article.reload.mastodon_id ], @mastodon.live
  end

  test "crash_before_save: 글 id 저장 전에 죽어도 다음 실행이 또 올리지 않는다" do
    @mastodon.after_post = -> { DyingResponse.new }
    assert_raises(WorkerKilled) { run_post_job }

    run_post_job

    assert_equal [ @article.reload.mastodon_id ], @mastodon.live
  end

  test "overlap: 같은 기사를 읽어 둔 두 실행이 겹쳐도 한 번만 올린다" do
    run_post_job(after_load: -> { run_post_job })

    assert_equal 1, @mastodon.live.size
  end

  test "discard_during_run: 기사를 읽어 둔 사이 폐기되면 올리지 않는다" do
    run_post_job(after_load: lambda {
      discard_article
      run_delete_job
    })

    assert_empty @mastodon.live
  end

  # 다른 연결의 폐기는 이 잠금을 기다린다. 한 연결만 쓰는 테스트라 기다리는 모습 대신 잠금을 확인한다.
  test "discard_during_run: 글을 올리고 id를 저장하는 동안 기사 행을 잠근다" do
    queries = []
    locked = nil
    @mastodon.after_post = lambda {
      locked = queries.any? { |sql| sql.include?("FOR UPDATE") } && queries.none? { |sql| sql.start_with?("RELEASE", "COMMIT") }
      nil
    }
    subscriber = ->(*, payload) { payload[:sql].include?("FOR UPDATE") ? queries.replace([ payload[:sql] ]) : queries << payload[:sql] }
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") { run_post_job }

    assert locked
  end

  test "delete_fails: 삭제 요청이 실패하면 다시 등록되고, 다음 시도가 글을 지운다" do
    run_post_job
    discard_article
    @mastodon.delete_status = 503
    assert_enqueued_with(job: SocialDeleteJob, args: [ @article.id ]) { run_delete_job }
    @mastodon.delete_status = nil

    run_delete_job

    assert_empty @mastodon.live
  end

  test "남은 결함 lost_response: 응답을 못 받고 다음 cron 전에 폐기되면 글이 남는다" do
    lose_response
    discard_article
    run_delete_job
    run_post_job

    assert_equal 1, @mastodon.live.size
  end

  test "남은 결함 lost_response_key_expired: 1시간이 지난 뒤 다시 올리면 중복된다" do
    lose_response
    @mastodon.forget_keys

    run_post_job

    assert_equal 2, @mastodon.live.size
  end

  private

  def lose_response
    @mastodon.after_post = -> { raise Faraday::TimeoutError }
    assert_raises(Faraday::TimeoutError) { run_post_job }
  end

  # after_load는 기사를 읽은 뒤 올리기 전(check_rate_limit)에 끼어든다.
  def run_post_job(after_load: nil)
    job = SocialPostJob.new
    job.define_singleton_method(:sleep) { |_seconds| nil }
    job.define_singleton_method(:check_rate_limit) do
      after_load&.call
      true
    end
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
