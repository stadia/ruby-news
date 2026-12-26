# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

module Articles
  # 사용자가 등록 폼·API로 제출한 기사의 저장·중복 판정·초기 반응(좋아요·요약 잡)을 묶는 유스케이스.
  # 반환값은 Success(Outcome(status: :created | :exists, article:)) 또는 Failure(ActiveModel::Errors)다.
  class SubmissionService < OperationService
    Outcome = Data.define(:status, :article)

    class Outcome
      #: () -> bool
      def created? = status == :created

      #: () -> bool
      def exists? = status == :exists
    end

    # db/schema.rb의 유니크 인덱스 이름과 일치해야 한다.
    URL_INDEXES = %w[index_articles_on_url index_articles_on_origin_url].freeze
    SLUG_INDEX = "index_articles_on_slug"

    #: (url: String, user: User) -> Dry::Monads::Result
    def call(url:, user:)
      article = Article.new(url:, origin_url: url, user: User.first_bot)
      save_outcome = step persist_submitted(article, user_id: user.id)
      step finalize_submission(article, save_outcome, user:)
    end

    private

    # 저장 결과를 :created, :discarded, :duplicate, :invalid 중 하나로 돌려준다. rescue를 저장에만 걸어,
    # 저장 이후 단계(like!·job)의 예외를 "이미 등록된 기사"로 오인하지 않게 한다.
    #: (Article article, user_id: Integer) -> Dry::Monads::Result
    def persist_submitted(article, user_id:)
      Success(save_submitted(article, user_id:))
    end

    #: (Article article, user_id: Integer) -> Symbol
    def save_submitted(article, user_id:)
      outcome = save_with_slug_retry(article)
      return article.discarded? ? :discarded : :created if outcome == :saved
      return :duplicate if outcome == :duplicate || prepared_url_taken?(article) ||
                           (article.duplicate_url? && only_url_conflicts?(article))

      :invalid
    rescue ActiveRecord::RecordNotUnique => e
      constraint = violated_constraint(e)
      # fedipub 콜백 등 기사 URL/slug와 무관한 위반은 사용자 중복 안내로 숨기지 않는다.
      logger.error "Article submission unique violation user=#{user_id} constraint=#{constraint.inspect} " \
                   "url=#{safe_log_url(article.url.to_s).inspect} " \
                   "error=#{e.class} cause=#{e.cause&.class} detail=#{safe_error_detail(e).inspect}"
      raise unless URL_INDEXES.include?(constraint) || constraint == SLUG_INDEX

      :duplicate
    end

    #: (Article article, Symbol save_outcome, user: User) -> Dry::Monads::Result
    def finalize_submission(article, save_outcome, user:)
      case save_outcome
      when :created
        user.like!(article)
        ArticleJob.perform_later(article.id)
        Success(Outcome.new(status: :created, article:))
      when :duplicate
        resolve_duplicate(article)
      when :discarded
        # 폐기된 행의 다른 오류는 보이지 않고 재등록 불가만 알린다.
        errors = ActiveModel::Errors.new(article)
        errors.add(:base, :discarded_url)
        Failure(errors)
      when :invalid
        # 폼에 없는 origin_url의 검증 항목명을 노출하지 않는다.
        if article.errors.of_kind?(:origin_url, :taken)
          article.errors.delete(:origin_url, :taken)
          article.errors.add(:base, :partial_duplicate)
        end
        Failure(article.errors)
      else
        raise "Unexpected article submission result: #{save_outcome.inspect}"
      end
    end

    #: (Article article) -> Dry::Monads::Result
    def resolve_duplicate(article)
      existing = existing_for(article)
      return Success(Outcome.new(status: :exists, article: existing)) if existing&.kept?

      # 중복 판정의 URL 오류만 안내 문구로 치환하고 다른 검증 오류는 보존한다.
      article.errors.delete(:url, :taken)
      article.errors.delete(:origin_url, :taken)
      article.errors.add(:base, existing ? :discarded_url : :submit_conflict)
      Failure(article.errors)
    end

    # 제출한 기사와 겹친 기존 기사. url과 origin_url이 서로 다른 기사와 겹칠 수 있으므로
    # 살아 있는 기사를 먼저 고른다.
    #: (Article article) -> Article?
    def existing_for(article)
      candidates = Article.where(url: article.url).or(Article.where(origin_url: article.origin_url))
      candidates.kept.first || candidates.first
    end

    # slug는 존재 확인 직후 INSERT하므로 그 사이에 같은 slug가 들어오면 유니크 인덱스에 걸린다.
    # 이 경우만 접미사를 붙여 한 번 다시 저장한다. 준비된 메타데이터를 재사용하며,
    # 재충돌은 save_submitted가 제약 이름으로 분류한다.
    #: (Article article) -> Symbol
    def save_with_slug_retry(article)
      article.save ? :saved : :invalid
    rescue ActiveRecord::RecordNotUnique => e
      raise unless violated_constraint(e) == SLUG_INDEX

      article.slug = "#{article.slug}-#{SecureRandom.hex(4)}"
      return :saved if article.save

      # 준비된 URL이 재검증에서 충돌하면 INSERT 위반과 같은 안내로 처리한다.
      only_url_conflicts?(article) ? :duplicate : :invalid
    end

    # 리다이렉트·정규화로 바뀐 url이 기존 기사와 겹치면(Article#abort_if_prepared_url_taken)
    # 그 url의 기사가 하나로 정해지므로 예전 INSERT 위반과 같이 중복으로 돌려준다.
    # 살아 있는 기사면 그 기사로 보내고, 소프트 삭제된 기사면 재등록 불가로 안내한다.
    #: (Article article) -> bool
    def prepared_url_taken?(article)
      article.errors.where(:url, :taken, prepared: true).any?
    end

    #: (Article article) -> bool
    def only_url_conflicts?(article)
      article.errors.any? && article.errors.all? do |error|
        %i[url origin_url].include?(error.attribute) && error.type == :taken
      end
    end

    #: (String url) -> String
    def safe_log_url(url)
      parsed = URI.parse(url)
      return "[invalid URL]" unless parsed.is_a?(URI::HTTP)

      parsed.user = nil
      parsed.password = nil
      parsed.query = nil
      parsed.fragment = nil
      parsed.to_s
    rescue URI::InvalidURIError
      "[invalid URL]"
    end

    # SQL/PG 오류 맥락은 남기되 키 값과 URL은 제거한다. inspect로 개행 로그 위조도 막는다.
    #: (ActiveRecord::RecordNotUnique error) -> String
    def safe_error_detail(error)
      error.message.gsub(/Key \((.*?)\)=\(.*\)(?= already exists\.)/m, 'Key (\1)=(FILTERED)')
           .gsub(%r{https?://[^\s'"]+}, "[FILTERED_URL]")
    end

    #: (ActiveRecord::RecordNotUnique error) -> String?
    def violated_constraint(error)
      cause = error.cause
      cause.result&.error_field(PG::Constants::PG_DIAG_CONSTRAINT_NAME) if cause.is_a?(PG::UniqueViolation)
    end
  end
end
