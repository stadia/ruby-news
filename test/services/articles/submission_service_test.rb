# frozen_string_literal: true

require "test_helper"

module Articles
  class SubmissionServiceTest < ActiveSupport::TestCase
    include ActiveJob::TestHelper

    test "신규 기사를 저장하면 :created 결과와 함께 등록자 좋아요·요약 잡을 등록한다" do
      response = Struct.new(:body, :status, :headers).new("<html><title>Submitted Article</title></html>", 200, {})
      result = nil

      SafeHttp.stub(:fetch, response) do
        assert_enqueued_with(job: ArticleJob) do
          result = SubmissionService.new.call(url: "https://example.com/fresh-submission", user: users(:john))
        end
      end

      assert_predicate result, :success?
      outcome = result.value!

      assert_predicate outcome, :created?
      assert_not_predicate outcome, :exists?
      assert_equal :created, outcome.status
      assert_equal "https://example.com/fresh-submission", outcome.article.url
      assert users(:john).likes?(outcome.article)
      assert_enqueued_with(job: ArticleJob, args: [ outcome.article.id ])
    end

    test "저장 이후(like!)에서 발생한 유니크 위반은 중복으로 오인하지 않고 전파한다" do
      response = Struct.new(:body, :status, :headers).new("<html><title>Post Save Conflict</title></html>", 200, {})
      error = unique_violation(:url)
      user = users(:john)

      SafeHttp.stub(:fetch, response) do
        user.stub(:like!, ->(*) { raise error }) do
          assert_same error, assert_raises(ActiveRecord::RecordNotUnique) {
            SubmissionService.new.call(url: "https://example.com/post-save-conflict", user:)
          }
        end
      end
    end

    test "분류할 수 없는 유니크 위반은 원래 예외를 전파한다" do
      article = new_article
      error = ActiveRecord::RecordNotUnique.new("unknown unique violation")

      with_article(article) do
        article.stub(:save, -> { raise error }) do
          assert_same error, assert_raises(ActiveRecord::RecordNotUnique) {
            SubmissionService.new.call(url: article.url, user: users(:john))
          }
        end
      end
    end

    test "URL 인덱스 위반은 중복이며 제약 이름과 오류 상세를 error로 남긴다" do
      existing = articles(:similar_article)
      error = unique_violation(:url)
      article = Article.new(url: existing.url, origin_url: existing.url, user: User.first_bot)
      messages = []

      result = Rails.logger.stub(:error, ->(message) { messages << message }) do
        with_article(article) do
          article.stub(:save, -> { raise error }) do
            SubmissionService.new.call(url: existing.url, user: users(:john))
          end
        end
      end

      assert_predicate result, :success?
      assert_predicate result.value!, :exists?
      assert_equal existing, result.value!.article
      assert messages.any? { |message| message.include?("index_articles_on_url") && message.include?("PG::UniqueViolation") }
    end

    test "slug 재시도도 충돌하면 한 번만 재시도하고 충돌로 돌려준다" do
      error = unique_violation(:slug)
      article = new_article
      saves = 0

      result = with_article(article) do
        article.stub(:save, -> { saves += 1; raise error }) do
          SubmissionService.new.call(url: article.url, user: users(:john))
        end
      end

      assert_equal 2, saves
      assert_predicate result, :failure?
      assert result.failure.of_kind?(:base, :submit_conflict)
    end

    test "slug 재시도 뒤 URL 충돌은 중복으로 처리한다" do
      existing = articles(:similar_article)
      errors = [ unique_violation(:slug), unique_violation(:url) ]
      article = Article.new(url: existing.url, origin_url: existing.url, user: User.first_bot)

      result = with_article(article) do
        article.stub(:save, -> { raise errors.shift }) do
          SubmissionService.new.call(url: existing.url, user: users(:john))
        end
      end

      assert_predicate result, :success?
      assert_predicate result.value!, :exists?
      assert_equal existing, result.value!.article
    end

    test "slug 재시도 뒤 알 수 없는 위반은 전파한다" do
      error = ActiveRecord::RecordNotUnique.new("fedipub unique violation")
      errors = [ unique_violation(:slug), error ]
      article = new_article

      with_article(article) do
        article.stub(:save, -> { raise errors.shift }) do
          assert_same error, assert_raises(ActiveRecord::RecordNotUnique) {
            SubmissionService.new.call(url: article.url, user: users(:john))
          }
        end
      end
    end

    test "호스트 표기가 다른 origin_url도 검증 전에 통일하고 기존 기사를 돌려준다" do
      existing = articles(:similar_article)
      result = nil

      assert_no_enqueued_jobs(only: ArticleJob) do
        assert_no_difference("Like.count") do
          result = SubmissionService.new.call(url: existing.url.sub("example.com", "EXAMPLE.COM"), user: users(:john))
        end
      end

      assert_predicate result, :success?
      assert_predicate result.value!, :exists?
      assert_equal existing, result.value!.article
    end

    test "fedipub의 실제 유니크 위반은 기사 중복으로 숨기지 않는다" do
      first = Fedipub::Activity.create!(actor: users(:john).fedipub_actor, action: "Create", entity: articles(:ruby_article))
      second = Fedipub::Activity.create!(actor: users(:john).fedipub_actor, action: "Create", entity: articles(:similar_article))
      error = begin
        Article.transaction(requires_new: true) { second.update_columns(uuid: first.uuid) }

        flunk "fedipub UUID 인덱스 위반이 필요하다"
      rescue ActiveRecord::RecordNotUnique => violation
        violation
      end
      article = new_article

      with_article(article) do
        article.stub(:save, -> { raise error }) do
          assert_same error, assert_raises(ActiveRecord::RecordNotUnique) {
            SubmissionService.new.call(url: article.url, user: users(:john))
          }
        end
      end
    end

    test "URL 오류만 안내로 바꾸고 사용자가 없는 오류는 보존한다" do
      article = new_article
      article.user = nil
      article.url = articles(:ruby_article).url
      article.origin_url = articles(:ruby_article).origin_url

      result = with_article(article) do
        SubmissionService.new.call(url: article.url, user: users(:john))
      end

      assert_predicate result, :failure?
      assert result.failure.of_kind?(:user, :blank)
    end

    test "중복 충돌에서도 URL 중복 오류만 안내로 바꾸고 다른 오류는 보존한다" do
      article = new_article
      failed_save = lambda do
        article.errors.add(:url, :taken, prepared: true)
        article.errors.add(:origin_url, :taken)
        article.errors.add(:user, :blank)
        false
      end

      result = with_article(article) do
        article.stub(:save, failed_save) do
          SubmissionService.new.call(url: article.url, user: users(:john))
        end
      end

      assert_predicate result, :failure?
      assert_equal [ [ :user, :blank ], [ :base, :submit_conflict ] ], result.failure.map { |error| [ error.attribute, error.type ] }
    end

    test "재시도 검증에서 준비된 URL이 중복되면 중복으로 돌려준다" do
      existing = articles(:similar_article)
      article = new_article
      original_save = article.method(:save)
      error = unique_violation(:slug)
      attempts = 0

      result = with_article(article) do
        article.stub(:save, -> {
          attempts += 1
          if attempts == 1
            article.url = existing.url
            raise error
          end
          original_save.call
        }) do
          SubmissionService.new.call(url: article.url, user: users(:john))
        end
      end

      assert_predicate result, :success?
      assert_predicate result.value!, :exists?
      assert_equal existing, result.value!.article
    end

    test "메타데이터 준비로 바뀐 url이 기존 기사와 겹치면 중복으로 돌려주고 그 기사를 찾는다" do
      existing = articles(:similar_article)
      redirect_to_existing = Object.new
      redirect_to_existing.define_singleton_method(:call) do |article|
        article.url = existing.url
        Dry::Monads::Success(article)
      end

      result = MetadataPreparationService.stub(:new, ->(*) { redirect_to_existing }) do
        SubmissionService.new.call(url: "https://tracking.example.net/click?id=1", user: users(:john))
      end

      assert_predicate result, :success?
      assert_predicate result.value!, :exists?
      assert_equal existing, result.value!.article
    end

    test "제출한 url 그대로 url만 겹치면 폼 오류로 남긴다" do
      existing = articles(:similar_article)
      article = Article.new(url: existing.url, origin_url: "https://example.com/other-origin", user: users(:john))

      result = with_article(article) do
        SubmissionService.new.call(url: existing.url, user: users(:john))
      end

      assert_predicate result, :failure?
      assert result.failure.of_kind?(:url, :taken)
    end

    test "폐기된 기존 기사와 겹치면 좋아요·잡 없이 discarded_url 오류로 실패한다" do
      result = nil

      assert_no_enqueued_jobs(only: ArticleJob) do
        assert_no_difference("Like.count") do
          result = SubmissionService.new.call(url: articles(:deleted_article).url, user: users(:john))
        end
      end

      assert_predicate result, :failure?
      assert_equal [ I18n.t("activerecord.errors.models.article.attributes.base.discarded_url") ], result.failure.full_messages
    end

    test "저장 시 자동 폐기된 기사는 다른 오류 없이 discarded_url만 돌려준다" do
      response = Struct.new(:body, :status, :headers).new("<html><title>Show HN: Filtered</title></html>", 200, {})
      result = nil

      SafeHttp.stub(:fetch, response) do
        assert_no_enqueued_jobs(only: ArticleJob) do
          assert_no_difference("Like.count") do
            result = SubmissionService.new.call(url: "https://example.com/show-hn-filtered", user: users(:john))
          end
        end
      end

      assert_predicate result, :failure?
      assert_equal [ I18n.t("activerecord.errors.models.article.attributes.base.discarded_url") ], result.failure.full_messages
    end

    test "origin_url만 겹치면 항목명 없이 partial_duplicate 오류로 실패한다" do
      existing = articles(:similar_article)
      existing.update_columns(origin_url: "https://example.com/partial-origin")

      result = SubmissionService.new.call(url: "https://example.com/partial-origin", user: users(:john))

      assert_predicate result, :failure?
      assert_equal [ I18n.t("activerecord.errors.models.article.attributes.base.partial_duplicate") ], result.failure.full_messages
      assert_not_includes result.failure.full_messages.join, Article.human_attribute_name(:origin_url)
    end

    test "등록 오류 번역은 모든 지원 로케일에 실제로 존재한다" do
      expected = {
        ko: [ "삭제되었거나 등록 대상에서 제외된 글의 URL입니다.", "등록 중 충돌이 발생했습니다. 잠시 후 다시 시도해 주세요." ],
        en: [ "This URL belongs to an article that was deleted or filtered out.", "A conflict occurred while registering. Please try again shortly." ],
        ja: [ "削除またはフィルタリングされた記事のURLのため、再登録できません。", "登録中に競合が発生しました。しばらくしてから再度お試しください。" ]
      }
      expected.each do |locale, messages|
        %w[discarded_url submit_conflict].zip(messages).each do |key, message|
          assert_equal message, I18n.t(key, scope: "activerecord.errors.models.article.attributes.base", locale: locale, fallback: false, raise: true)
        end
        assert I18n.exists?("activerecord.errors.models.article.attributes.base.partial_duplicate", locale, fallback: false)
      end
    end

    test "충돌 로그는 사용자와 안전한 URL을 남기고 인증 정보와 쿼리를 숨긴다" do
      articles(:similar_article).update_columns(origin_url: "https://example.com/path)?token=secret")
      error = unique_violation(:origin_url)
      article = new_article
      article.url = "https://alice:password@example.com/signed?token=secret&line=%0Aforged"
      messages = []
      Rails.logger.stub(:error, ->(message) { messages << message }) do
        with_article(article) do
          article.stub(:save, -> { raise error }) do
            SubmissionService.new.call(url: article.url, user: users(:john))
          end
        end
      end
      message = messages.join

      assert_includes message, "https://example.com/signed"
      assert_includes message, "user=#{users(:john).id}"
      assert_includes message, "Key (origin_url)=(FILTERED)"
      assert_not_includes message, "password"
      assert_not_includes message, "secret"
      assert_not_includes message, "forged"
    end

    private

    def with_article(article, &block)
      Article.stub(:new, ->(*) { article }, &block)
    end

    def new_article
      Article.new(url: "https://example.com/submission-test", origin_url: "https://example.com/submission-test", user: users(:john))
    end

    def unique_violation(column)
      Article.transaction(requires_new: true) do
        articles(:ruby_article).update_columns(column => articles(:similar_article).public_send(column))
      end

      flunk "실제 PostgreSQL 유니크 위반이 필요하다"
    rescue ActiveRecord::RecordNotUnique => error
      error
    end
  end
end
