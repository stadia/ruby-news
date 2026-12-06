# frozen_string_literal: true

# rbs_inline: enabled

require "test_helper"

# 썸네일 예약 단계(Articles::ThumbnailStep). 이미지 생성 자체는 ArticleThumbnailJob·Articles::Thumbnail이 맡는다.
class Articles::ThumbnailStepTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper

  setup do
    @article = articles(:ruby_article)
    @article.update!(summary_key: [ "요점" ], title_ko: "제목", is_youtube: false)
  end

  def schedule(article = @article, will_discard: false)
    Articles::ThumbnailStep.schedule(article, will_discard:)
  end

  test "예약 조건을 모두 갖추면 ArticleThumbnailJob을 예약한다" do
    result = nil
    assert_enqueued_with(job: ArticleThumbnailJob, args: [ @article.id ]) { result = schedule }

    assert_predicate result, :success?
  end

  test "이미 썸네일이 있으면 예약하지 않고 성공으로 넘긴다" do
    @article.thumbnail.attach(io: StringIO.new("png"), filename: "t.png", content_type: "image/png")

    result = nil
    assert_no_enqueued_jobs(only: ArticleThumbnailJob) { result = schedule }

    assert_predicate result, :success?
  end

  test "정리된 기사나 slug·title_ko가 없는 기사는 :invalid_article로 건너뛴다" do
    @article.title_ko = ""

    assert_no_enqueued_jobs(only: ArticleThumbnailJob) do
      assert_equal :invalid_article, schedule.failure
    end
  end

  test "정리 예정인 무관 기사에 썸네일을 만들지 않는다" do
    result = nil
    assert_no_enqueued_jobs(only: ArticleThumbnailJob) do
      result = schedule(will_discard: true)
    end

    assert_predicate result, :failure?
    assert_equal :unrelated_article, result.failure
  end

  test "summary_key가 비어 있으면 :no_summary_key로 건너뛴다" do
    @article.summary_key = []

    assert_no_enqueued_jobs(only: ArticleThumbnailJob) do
      assert_equal :no_summary_key, schedule.failure
    end
  end

  test "오늘 만든 썸네일이 상한을 넘으면 예약하지 않지만 성공으로 넘긴다" do
    result = nil

    Articles::ThumbnailStep.stub(:daily_limit_reached?, true) do
      assert_no_enqueued_jobs(only: ArticleThumbnailJob) { result = schedule }
    end

    assert_predicate result, :success?
  end

  test "YouTube 기사는 일일 상한과 관계없이 예약한다" do
    @article.is_youtube = true

    Articles::ThumbnailStep.stub(:daily_limit_reached?, true) do
      assert_enqueued_with(job: ArticleThumbnailJob, args: [ @article.id ]) { schedule }
    end
  end
end
