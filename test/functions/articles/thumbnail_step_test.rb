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

  # 다른 기사들에 오늘 만든 썸네일을 붙인다. 기본값은 일일 상한 집계에 들어가는 기사다.
  def attach_thumbnails(count, **columns)
    others = Article.where.not(id: @article.id).order(:id).where.missing(:thumbnail_attachment).limit(count).to_a

    assert_equal count, others.size, "픽스처 기사가 모자란다"
    others.each do |other|
      other.update_columns({ slug: "thumb-#{other.id}", title_ko: "제목", is_youtube: false, deleted_at: nil,
                             created_at: Time.zone.now }.merge(columns))
      other.thumbnail.attach(io: StringIO.new("png"), filename: "t.png", content_type: "image/png")
    end
  end

  test "예약 조건을 모두 갖추면 ArticleThumbnailJob을 예약하고 :scheduled를 반환한다" do
    result = nil
    assert_enqueued_with(job: ArticleThumbnailJob, args: [ @article.id ]) { result = schedule }

    assert_equal :scheduled, result
  end

  test "이미 썸네일이 있으면 예약하지 않고 :already_attached를 반환한다" do
    @article.thumbnail.attach(io: StringIO.new("png"), filename: "t.png", content_type: "image/png")

    result = nil
    assert_no_enqueued_jobs(only: ArticleThumbnailJob) { result = schedule }

    assert_equal :already_attached, result
  end

  {
    "정리된 기사" => ->(a) { a.deleted_at = Time.zone.now },
    "slug가 없는 기사" => ->(a) { a.slug = "" },
    "title_ko가 없는 기사" => ->(a) { a.title_ko = "" }
  }.each do |label, invalidate|
    test "#{label}는 :invalid_article로 건너뛴다" do
      invalidate.call(@article)

      assert_no_enqueued_jobs(only: ArticleThumbnailJob) do
        assert_equal :invalid_article, schedule
      end
    end
  end

  test "정리 예정인 무관 기사에 썸네일을 만들지 않는다" do
    result = nil
    assert_no_enqueued_jobs(only: ArticleThumbnailJob) do
      result = schedule(will_discard: true)
    end

    assert_equal :unrelated_article, result
  end

  test "summary_key가 비어 있으면 :no_summary_key로 건너뛴다" do
    @article.summary_key = []

    assert_no_enqueued_jobs(only: ArticleThumbnailJob) do
      assert_equal :no_summary_key, schedule
    end
  end

  test "오늘 만든 썸네일이 상한(5건)과 같으면 예약한다" do
    attach_thumbnails(5)

    assert_enqueued_with(job: ArticleThumbnailJob, args: [ @article.id ]) { assert_equal :scheduled, schedule }
  end

  test "오늘 만든 썸네일이 상한을 넘으면 예약하지 않고 :daily_limit_reached를 반환한다" do
    attach_thumbnails(6)

    result = nil
    assert_no_enqueued_jobs(only: ArticleThumbnailJob) { result = schedule }

    assert_equal :daily_limit_reached, result
  end

  test "YouTube·어제 만든·정리된·미확정 기사의 썸네일은 일일 상한에 세지 않는다" do
    attach_thumbnails(5)
    attach_thumbnails(1, is_youtube: true)
    attach_thumbnails(1, created_at: 1.day.ago.beginning_of_day)
    attach_thumbnails(1, deleted_at: Time.zone.now)
    attach_thumbnails(1, slug: nil)

    assert_enqueued_with(job: ArticleThumbnailJob, args: [ @article.id ]) { assert_equal :scheduled, schedule }
  end

  test "YouTube 기사는 일일 상한과 관계없이 예약한다" do
    attach_thumbnails(6)
    @article.is_youtube = true

    result = nil
    assert_enqueued_with(job: ArticleThumbnailJob, args: [ @article.id ]) { result = schedule }

    assert_equal :scheduled, result
  end
end
