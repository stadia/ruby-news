# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# ArticleAgentsService 파이프라인의 윤문 단계. HumanMonolithAgent로 요약을 다듬어 저장하고,
# 결과(반영·건너뜀·실패)를 humanize_status와 로그에 남긴다(단, 저장 뒤 커밋 여부를 확인하지
# 못하면 상태를 덮어쓰지 않고 로그만 남긴다). 반환값은 Success(article) 또는 Failure(Symbol)이며,
# 윤문은 보조 단계라 호출부 파이프라인은 결과와 관계없이 다음 단계로 간다.
module Articles
  class HumanizeService < OperationService
    #: (Article article) -> Dry::Monads::Result
    def call(article)
      content, humanized = step request_and_extract(article)
      step save_humanized(article, humanized)
      step log_applied(article, humanized, content)
    end

    private

    # 에이전트 호출·응답 해석의 예외만 rescue한다. else의 skip_humanize에서 로깅 등 후처리 예외가
    # 날 수 있어, 이미 기록한 skipped 상태를 failed로 덮어쓰지 않도록 여기서 잡지 않는다.
    #: (Article article) -> Dry::Monads::Result
    def request_and_extract(article)
      message = HumanMonolithAgent.chat.ask(ArticleHumanizer.prompt(article))
      content = Articles::AgentResponse.structured(message)
      extraction = ArticleHumanizer.extract(content)
    rescue StandardError => e
      fail_humanize(article, e, stage: :agent, message: "Failed to humanize article #{article.id}")
    else
      case extraction
      when ArticleHumanizer::Skipped then skip_humanize(article, extraction, content)
      when ArticleHumanizer::Humanized then Success([ content, extraction ])
      else
        # extract에 새 결과 타입이 생기면 Sorbet이 이 분기를 정적 오류로 잡는다.
        T.absurd(extraction)
      end
    end

    #: (Article article, ArticleHumanizer::Humanized humanized, Hash[String, untyped] content) -> Dry::Monads::Result
    def log_applied(article, humanized, content)
      log_dropped_fields(article, humanized)
      logger.info "Humanize metrics for article #{article.id}: #{content['metrics']}"
      Success(article)
    end

    # 윤문 필드와 결과(humanize_status)를 같은 update!로 저장한다. 저장하지 못한 값이 메모리에
    # 남으면 이후 단계(무관 기사 정리의 discard!)가 함께 저장할 수 있으므로 되돌린다.
    #
    # update!는 커밋 뒤 after_commit 콜백(RSS 캐시·IndexNow)의 예외도 다시 던진다. 명시적
    # 트랜잭션 안에서 update!가 끝났는지(saved)와 DB 재조회(commit_state)로 세 갈래를 나눈다:
    # - :committed: 커밋 뒤 콜백 실패. 이미 저장됐으므로 실패로 기록하지 않고 Success를 반환한다.
    # - :unknown: 커밋 여부 조회 자체가 실패. 이미 반영됐을 수 있어 상태를 덮어쓰지 않고 로그만 남긴다.
    #   (커밋 완료 뒤면 restore_attributes는 커밋된 값을 유지하고, 롤백 뒤면 원래 값으로 되돌린다.)
    # - :not_committed: 실제 저장/커밋 실패. 메모리를 되돌리고 failed 상태를 기록한다.
    #: (Article article, ArticleHumanizer::Humanized humanized) -> Dry::Monads::Result
    def save_humanized(article, humanized)
      attributes = humanized.to_attributes.merge(humanize_status: ArticleHumanizer.status(humanized))
      saved = false #: bool
      begin
        Article.transaction do
          article.update!(attributes)
          saved = true
        end
      rescue StandardError => e
        state = saved ? commit_state(article, attributes[:humanize_status]) : :not_committed
        return post_commit_failure(article, e) if state == :committed

        article.restore_attributes(attributes.keys)
        return unconfirmed_save(article, e) if state == :unknown

        return fail_humanize(article, e, stage: :save, message: "Failed to save humanized article #{article.id}")
      end
      Success(article)
    end

    # saved는 COMMIT 전에 켜진다. COMMIT 자체가 실패할 수도 있으므로(직렬화 실패·연결 오류) 이번에
    # 쓴 humanize_status가 DB에 실제로 있는지 다시 읽어 :committed / :not_committed / :unknown을 돌려준다.
    #: (Article article, Hash[String, untyped] status) -> Symbol
    def commit_state(article, status)
      Article.where(id: article.id).pick(:humanize_status) == status ? :committed : :not_committed
    rescue ActiveRecord::ActiveRecordError => e
      logger.warn "Failed to confirm commit state for article #{article.id}: #{e.class}: #{e.message}",
                  { article_id: article.id, error: e.class.name }, e
      :unknown
    end

    # 커밋 여부를 모르면 이미 반영됐을 수 있는 윤문을 failed로 덮어쓰지 않고 로그만 남긴 뒤 Failure를 돌려준다.
    #: (Article article, StandardError error) -> Dry::Monads::Result
    def unconfirmed_save(article, error)
      logger.error "Humanized article #{article.id} save could not be confirmed: #{error.class}: #{error.message}",
                   { article_id: article.id, stage: "save_unconfirmed", error: error.class.name }, error
      Failure(ArticleHumanizer::FAILED_REASON.to_sym)
    end

    #: (Article article, StandardError error) -> Dry::Monads::Result
    def post_commit_failure(article, error)
      logger.error "Humanized article #{article.id} was saved but an after commit callback failed: " \
                   "#{error.class}: #{error.message}", { article_id: article.id, error: error.class.name }
      Success(article)
    end

    # 본문은 반영됐지만 요점이나 상세 중 일부가 원 요약 값으로 남은 경우. 원 요약에 그 필드가 원래 없었을 수도
    # 있어 계약 위반으로 단정하지 않고 info로 남긴다. 조회는 humanize_partially_applied로 한다.
    #: (Article article, ArticleHumanizer::Humanized humanized) -> void
    def log_dropped_fields(article, humanized)
      dropped = humanized.dropped_keys
      return if dropped.empty?

      logger.info "Humanize partially applied for article #{article.id}: kept existing #{dropped.join(', ')}",
                  { article_id: article.id, dropped: }
    end

    # 기록을 먼저 해서 로깅이 실패해도 상태는 남긴다.
    #: (Article article, StandardError error, stage: Symbol, message: String) -> Dry::Monads::Result
    def fail_humanize(article, error, stage:, message:)
      record_humanize_status(article, ArticleHumanizer.failed_status(error, stage:))
      logger.error "#{message}: #{error.class}: #{error.message}",
                   { article_id: article.id, stage: stage.to_s, error: error.class.name }
      Failure(ArticleHumanizer::FAILED_REASON.to_sym)
    end

    # 건너뜀·실패 기록은 다른 속성 변경 없이 컬럼만 쓴다(update_column). 저장 실패로 메모리에 남은
    # 다른 변경을 함께 저장하지 않고, 검증과 콜백(RSS 캐시·IndexNow)도 건너뛴다. DB 오류로 기록하지
    # 못해도 윤문 결과(Failure)는 그대로 돌려주도록 로그만 남긴다. update_column은 DB 쓰기 전에
    # 메모리 값을 바꾸고 변경 추적을 지우므로, 실패하면 이전 값으로 되돌리고 dirty 추적을 정리한다
    # (호출 시점에 humanize_status는 직전 restore_attributes로 깨끗한 상태를 전제한다).
    #: (Article article, Hash[String, untyped] status) -> void
    def record_humanize_status(article, status)
      previous = article[:humanize_status]
      article.update_column(:humanize_status, status)
    rescue ActiveRecord::ActiveRecordError => e
      article[:humanize_status] = previous
      article.clear_attribute_changes([ :humanize_status ])
      logger.error "Failed to record humanize status for article #{article.id}: #{e.class}: #{e.message}",
                   { article_id: article.id, status: }, e
    end

    # 파이프라인은 윤문 실패를 무시하고 진행하므로, 건너뛴 사유를 로그와 humanize_status에 남긴다.
    # 과윤문 롤백은 모델의 정상 판단이라 info, 응답이 계약을 어긴 경우는 warn이다.
    # 응답 클래스를 함께 남겨 JSON이 아닌 응답(String)과 형식이 틀린 Hash를 구분한다.
    #: (Article article, ArticleHumanizer::Skipped skipped, untyped content) -> Dry::Monads::Result
    def skip_humanize(article, skipped, content)
      record_humanize_status(article, ArticleHumanizer.status(skipped))
      message = "Humanize skipped for article #{article.id}: #{skipped.reason} (response #{content.class})"
      payload = { article_id: article.id, reason: skipped.reason, response_class: content.class.name }
      skipped.aborted? ? logger.info(message, payload) : logger.warn(message, payload)
      Failure(skipped.reason)
    end
  end
end
