# frozen_string_literal: true

# rbs_inline: enabled

require "test_helper"

# 윤문 서비스(Articles::HumanizeService) 단위 테스트. 파이프라인 안에서 윤문이 실패·건너뛰어도
# 이후 단계가 이어지는지는 test/services/article_agents_service_test.rb가 맡는다.
module Articles
  class HumanizeServiceTest < ActiveSupport::TestCase
    # ruby_llm 2.0의 스키마 응답은 content에 JSON 문자열, parsed에 Hash를 담는다.
    def llm_message(payload)
      raw_message(payload.to_json)
    end

    # 모델이 스키마를 어기고 JSON이 아닌 텍스트를 돌려준 경우
    def raw_message(content)
      RubyLLM::Message.new(role: :assistant, content:, finish_reason: "stop")
    end

    def build_humanize_chat(response, &capture)
      chat = Object.new
      chat.define_singleton_method(:ask) do |prompt|
        capture&.call(prompt)
        response
      end
      chat
    end

    def assert_logged(messages, *fragments)
      assert messages.any? { |message| fragments.all? { message.include?(it) } }, "#{fragments} 로그가 없다: #{messages}"
    end

    # 서비스의 logger(OperationService#logger)가 Rails.logger를 돌려주므로 해당 레벨 메서드를
    # 스텁해 메시지를 모은다. 다른 레벨은 스텁하지 않아 레벨이 바뀌면 단언이 실패한다.
    def capture_logs(level)
      messages = []
      Rails.logger.stub(level, ->(message = nil, *_rest, &block) { messages << (message || block&.call).to_s }) { yield }
      messages
    end

    # capture_logs는 메시지만 모으므로 SemanticLogger payload를 확인할 때 쓴다.
    def capture_log_payloads(level)
      entries = []
      Rails.logger.stub(level, ->(message = nil, payload = nil, *_rest) { entries << [ message.to_s, payload ] }) { yield }
      entries
    end

    AT = "2026-10-12T10:00:00+09:00"

    def run_humanize_with(article, response)
      HumanMonolithAgent.stub(:chat, build_humanize_chat(response)) do
        HumanizeService.new.call(article)
      end
    end

    def failing_chat(error)
      chat = Object.new
      chat.define_singleton_method(:ask) { |_prompt| raise error }
      chat
    end

    def full_humanize_response
      llm_message({
        "summary_key" => [ "요점" ],
        "summary_detail" => { "introduction" => "도입", "conclusion" => "결론" },
        "summary_body" => "다듬은 요약"
      })
    end

    test "서비스는 OperationService를 상속한다" do
      service = HumanizeService.new

      assert_kind_of OperationService, service
    end

    test "HumanMonolithAgent의 구조화된 응답으로 summary_* 필드를 갱신한다" do
      article = articles(:ruby_article)
      article.update!(
        summary_key: [ "첫 요점", "둘째 요점" ],
        summary_detail: { "introduction" => "도입 문장", "conclusion" => "마무리 문장" },
        summary_body: "원본 요약"
      )

      humanize_response = llm_message({
        "summary_key" => [ "다듬은 첫 요점", "다듬은 둘째 요점" ],
        "summary_detail" => { "introduction" => "다듬은 도입 문장", "conclusion" => "다듬은 마무리 문장" },
        "summary_body" => "### 공격 개요\n\n운문 결과 본문입니다.",
        "metrics" => { "change_rate" => 0.18, "grade" => "A" },
        "over_polish_aborted" => false
      })

      captured_prompt = nil
      chat = build_humanize_chat(humanize_response) { |prompt| captured_prompt = prompt }

      result = nil
      infos = capture_logs(:info) do
        HumanMonolithAgent.stub(:chat, chat) do
          result = HumanizeService.new.call(article)
        end
      end

      assert_predicate result, :success?
      assert_equal article, result.value!
      assert_includes captured_prompt, "summary_key"
      assert_includes captured_prompt, "도입 문장"
      assert_equal [ "다듬은 첫 요점", "다듬은 둘째 요점" ], article.reload.summary_key
      assert_equal({ "introduction" => "다듬은 도입 문장", "conclusion" => "다듬은 마무리 문장" }, article.summary_detail)
      assert_equal "### 공격 개요\n\n운문 결과 본문입니다.", article.summary_body
      assert_logged infos, "Humanize metrics for article #{article.id}", "0.18"
    end

    test "over_polish_aborted=true이면 article을 갱신하지 않고 실패를 반환한다" do
      article = articles(:ruby_article)
      article.update!(summary_body: "원본 요약")

      aborted_response = llm_message({
        "summary_key" => [ "다른 요점" ],
        "summary_detail" => {},
        "summary_body" => "롤백 전에 모델이 쓴 다른 본문",
        "over_polish_aborted" => true
      })

      chat = build_humanize_chat(aborted_response)

      result = nil
      infos = capture_logs(:info) do
        HumanMonolithAgent.stub(:chat, chat) do
          result = HumanizeService.new.call(article)
        end
      end

      assert_equal :humanize_aborted, result.failure
      assert_equal "원본 요약", article.reload.summary_body
      assert_logged infos, "article #{article.id}", "humanize_aborted"
    end

    test "gate_unverified=true이면 article을 갱신하지 않고 경고와 함께 실패를 반환한다" do
      article = articles(:ruby_article)
      article.update!(summary_body: "원본 요약")
      chat = build_humanize_chat(llm_message({ "summary_body" => "게이트를 거치지 않은 본문", "gate_unverified" => true }))

      result = nil
      warns = capture_logs(:warn) do
        HumanMonolithAgent.stub(:chat, chat) do
          result = HumanizeService.new.call(article)
        end
      end

      assert_equal :humanize_gate_unverified, result.failure
      assert_equal "원본 요약", article.reload.summary_body
      assert_logged warns, "article #{article.id}", "humanize_gate_unverified"
    end

    # 모델이 JSON이 아닌 텍스트를 돌려주면 parsed가 JSON::ParserError를 낸다.
    # 이때 article을 건드리지 않고 :humanize_invalid_response로 끝나며, 사유가 warn 로그에
    # 남아야 한다. (코드 펜스로 감싼 JSON은 Articles::AgentResponse.structured가 풀어
    # 주므로 여기 해당하지 않는다.)
    test "응답이 JSON이 아니면 article을 갱신하지 않고 실패를 반환한다" do
      article = articles(:ruby_article)
      article.update!(summary_body: "원본 요약")

      raw_response = raw_message("summary_body: 윤문된 본문")

      chat = build_humanize_chat(raw_response)

      result = nil
      warnings = capture_logs(:warn) do
        HumanMonolithAgent.stub(:chat, chat) do
          result = HumanizeService.new.call(article)
        end
      end

      assert_equal :humanize_invalid_response, result.failure
      assert_equal "원본 요약", article.reload.summary_body
      assert_logged warnings, "article #{article.id}", "humanize_invalid_response"
    end

    test "빈 요점 응답으로 기존 요점을 지우지 않는다" do
      article = articles(:ruby_article)
      article.update!(summary_key: [ "기존 요점" ], summary_body: "원본 요약")

      chat = build_humanize_chat(llm_message({ "summary_key" => [], "summary_body" => "다듬은 요약" }))

      result = nil
      HumanMonolithAgent.stub(:chat, chat) do
        result = HumanizeService.new.call(article)
      end

      assert_predicate result, :success?
      assert_equal article, result.value!
      assert_equal [ "기존 요점" ], article.reload.summary_key
      assert_equal "다듬은 요약", article.summary_body
    end

    # 에이전트 호출 예외는 :humanize_failed를 반환하고, 로그에 예외 클래스를
    # 남겨 원인을 구분할 수 있어야 한다.
    test "예외가 나면 예외 클래스를 로그에 남기고 :humanize_failed를 반환한다" do
      article = articles(:ruby_article)
      chat = Object.new
      chat.define_singleton_method(:ask) { |_prompt| raise Faraday::TimeoutError, "timed out" }

      result = nil
      errors = capture_logs(:error) do
        HumanMonolithAgent.stub(:chat, chat) do
          result = HumanizeService.new.call(article)
        end
      end

      assert_equal :humanize_failed, result.failure
      assert_logged errors, "article #{article.id}", "Faraday::TimeoutError"
    end

    test "저장에 실패하면 메모리상 윤문 필드를 원래 값으로 되돌린다" do
      article = articles(:ruby_article)
      article.update!(summary_key: [ "기존 요점" ], summary_body: "원본 요약")
      article.url = articles(:similar_article).url # update!가 검증에서 실패하도록 한다

      chat = build_humanize_chat(llm_message({ "summary_key" => [ "새 요점" ], "summary_body" => "다듬은 요약" }))

      result = nil
      errors = capture_logs(:error) do
        HumanMonolithAgent.stub(:chat, chat) do
          result = HumanizeService.new.call(article)
        end
      end

      assert_equal :humanize_failed, result.failure
      assert_equal "원본 요약", article.summary_body # reload 없이 메모리 값을 본다
      assert_equal [ "기존 요점" ], article.summary_key
      assert_logged errors, "article #{article.id}", "ActiveRecord::RecordInvalid"
    end

    test "비정상 상세 응답으로 기존 상세를 지우지 않는다" do
      article = articles(:ruby_article)
      article.update!(summary_detail: { "introduction" => "기존 도입", "conclusion" => "기존 결론" }, summary_body: "원본 요약")

      chat = build_humanize_chat(llm_message({
        "summary_detail" => { "introduction" => "", "conclusion" => "" }, "summary_body" => "다듬은 요약"
      }))

      HumanMonolithAgent.stub(:chat, chat) { HumanizeService.new.call(article) }

      assert_equal({ "introduction" => "기존 도입", "conclusion" => "기존 결론" }, article.reload.summary_detail)
      assert_equal "다듬은 요약", article.summary_body
    end

    # 윤문 결과는 humanize_status에 남겨 반영되지 않은 기사를 조회할 수 있게 한다.
    test "반영한 결과를 humanize_status에 남긴다" do
      article = articles(:ruby_article)

      travel_to Time.zone.parse(AT) do
        run_humanize_with(article, full_humanize_response)
      end

      assert_equal({ "outcome" => "applied", "dropped" => [], "at" => AT }, article.reload.humanize_status)
    end

    test "일부 필드만 반영하면 빠진 필드를 기록하고 payload와 함께 로그로 남긴다" do
      article = articles(:ruby_article)

      entries = capture_log_payloads(:info) do
        run_humanize_with(article, llm_message({ "summary_key" => "문자열 요점", "summary_body" => "다듬은 요약" }))
      end

      status = article.reload.humanize_status

      assert_equal "applied", status["outcome"]
      assert_equal %w[summary_key summary_detail], status["dropped"]
      message, payload = entries.find { |entry| entry.first.include?("partially applied") }

      assert_includes message, "summary_key, summary_detail"
      assert_equal({ article_id: article.id, dropped: %i[summary_key summary_detail] }, payload)
    end

    test "건너뛴 사유를 humanize_status와 로그 payload에 남긴다" do
      article = articles(:ruby_article)

      entries = capture_log_payloads(:warn) do
        run_humanize_with(article, raw_message("JSON이 아닌 응답"))
      end

      assert_equal({ "outcome" => "skipped", "reason" => "humanize_invalid_response" },
                   article.reload.humanize_status.except("at"))
      assert_equal({ article_id: article.id, reason: :humanize_invalid_response, response_class: "String" },
                   entries.find { |message, _| message.include?("Humanize skipped") }&.last)
    end

    test "에이전트 호출 예외를 stage와 예외 클래스로 남긴다" do
      article = articles(:ruby_article)

      entries = capture_log_payloads(:error) do
        HumanMonolithAgent.stub(:chat, failing_chat(Faraday::TimeoutError.new("timed out"))) do
          HumanizeService.new.call(article)
        end
      end

      assert_equal({ "outcome" => "failed", "reason" => "humanize_failed", "stage" => "agent", "error" => "Faraday::TimeoutError" },
                   article.reload.humanize_status.except("at"))
      assert_equal({ article_id: article.id, stage: "agent", error: "Faraday::TimeoutError" },
                   entries.find { |message, _| message.include?("Failed to humanize") }&.last)
    end

    test "저장 검증에 실패하면 stage를 save로 남기고 updated_at은 건드리지 않는다" do
      article = articles(:ruby_article)
      updated_at = article.updated_at
      article.url = nil # update!가 presence 검증에서 실패하도록 한다

      result = nil
      capture_logs(:error) { result = run_humanize_with(article, full_humanize_response) }

      assert_equal :humanize_failed, result.failure
      article.reload

      assert_equal({ "outcome" => "failed", "reason" => "humanize_failed", "stage" => "save", "error" => "ActiveRecord::RecordInvalid" },
                   article.humanize_status.except("at"))
      assert_equal updated_at, article.updated_at
    end

    # update!는 커밋 뒤 after_commit 콜백 예외를 다시 던진다. 이때 윤문은 이미 저장됐으므로
    # 실패로 덮어쓰지 않는다.
    test "커밋 뒤 콜백이 실패해도 applied 기록을 유지한다" do
      article = articles(:ruby_article)

      result = nil
      errors = capture_logs(:error) do
        article.stub(:enqueue_index_now, -> { raise "index now down" }) do
          result = run_humanize_with(article, full_humanize_response)
        end
      end

      assert_predicate result, :success?
      assert_equal article, result.value!
      assert_equal "다듬은 요약", article.reload.summary_body
      assert_equal "applied", article.humanize_status["outcome"]
      assert_logged errors, "article #{article.id}", "after commit"
    end

    # update!는 끝났지만 COMMIT이 실패하면(직렬화 실패·연결 오류) 저장되지 않았으므로 실패로 기록한다.
    test "COMMIT이 실패하면 커밋 후 실패로 오인하지 않고 failed로 남긴다" do
      article = articles(:ruby_article)
      article.update_column(:summary_body, "원본 요약")
      failing_commit = lambda do |&block|
        Article.connection.transaction(requires_new: true) do
          block.call
          raise ActiveRecord::Rollback
        end
        raise ActiveRecord::SerializationFailure, "could not serialize access"
      end

      result = nil
      capture_logs(:error) do
        Article.stub(:transaction, failing_commit) { result = run_humanize_with(article, full_humanize_response) }
      end

      assert_equal :humanize_failed, result.failure
      article.reload

      assert_equal "원본 요약", article.summary_body
      assert_equal({ "outcome" => "failed", "reason" => "humanize_failed", "stage" => "save",
                     "error" => "ActiveRecord::SerializationFailure" }, article.humanize_status.except("at"))
    end

    # 커밋 뒤 콜백이 실패했는데 커밋 여부를 다시 읽지도 못하면, 이미 반영됐을 수 있는 윤문을
    # failed로 덮어쓰지 않고 메모리만 되돌린 뒤 확인 실패 로그와 payload를 남긴다.
    test "커밋 여부를 확인하지 못하면 상태를 덮어쓰지 않는다" do
      article = articles(:ruby_article)
      article.update_column(:summary_body, "원본 요약")
      after_commit_failed = false
      original_where = Article.method(:where)
      guarded_where = lambda do |*args, **kwargs|
        raise ActiveRecord::ConnectionNotEstablished, "db down" if after_commit_failed

        original_where.call(*args, **kwargs)
      end

      result = nil
      warnings = []
      entries = capture_log_payloads(:error) do
        Rails.logger.stub(:warn, ->(message = nil, *_rest, &block) { warnings << (message || block&.call).to_s }) do
          article.stub(:enqueue_index_now, -> { after_commit_failed = true; raise "index now down" }) do
            Article.stub(:where, guarded_where) do
              result = run_humanize_with(article, full_humanize_response)
            end
          end
        end
      end

      assert_equal :humanize_failed, result.failure
      # 커밋이 이미 완료된 뒤 after_commit에서 실패했으므로 메모리도 커밋된 윤문본을 유지한다.
      assert_equal "다듬은 요약", article.summary_body
      assert_not article.summary_body_changed?
      assert_logged warnings, "article #{article.id}", "ActiveRecord::ConnectionNotEstablished"
      message, payload = entries.find { |msg, _| msg.include?("could not be confirmed") }

      assert_includes message, "article #{article.id}"
      assert_equal({ article_id: article.id, stage: "save_unconfirmed", error: "RuntimeError" }, payload)

      article.reload

      assert_equal "다듬은 요약", article.summary_body
      assert_equal "applied", article.humanize_status["outcome"]
    end

    # 상태 기록이 실패해도 윤문 결과는 그대로 돌려준다. 메모리의 humanize_status와 dirty 추적도
    # 되돌려 이후 단계의 save가 반영되지 않은 상태를 저장하지 않게 한다.
    test "상태 기록이 실패해도 Failure를 돌려주고 메모리 값을 되돌린다" do
      article = articles(:ruby_article)
      article.update_column(:humanize_status, { "outcome" => "pending" })
      article.url = nil

      result = nil
      errors = capture_logs(:error) do
        # 실제 update_column처럼 메모리 값을 바꾸고 변경 추적을 지운 뒤 DB 쓰기에서 실패시킨다.
        # _update_record는 Rails 내부 API이므로 Rails 업그레이드 시 시그니처 변경을 확인한다.
        Article.stub(:_update_record, ->(*) { raise ActiveRecord::StatementInvalid, "db down" }) do
          result = run_humanize_with(article, full_humanize_response)
        end
      end

      assert_equal :humanize_failed, result.failure
      assert_equal({ "outcome" => "pending" }, article.humanize_status)
      assert_not article.humanize_status_changed?
      assert_logged errors, "Failed to record humanize status", "ActiveRecord::StatementInvalid"
    end

    test "기존 humanize_status가 nil일 때도 상태 기록 실패 시 nil과 비변경 상태를 복구한다" do
      article = articles(:ruby_article)
      article.update_column(:humanize_status, nil)
      article.url = nil

      result = nil
      capture_logs(:error) do
        Article.stub(:_update_record, ->(*) { raise ActiveRecord::StatementInvalid, "db down" }) do
          result = run_humanize_with(article, full_humanize_response)
        end
      end

      assert_equal :humanize_failed, result.failure
      assert_nil article.humanize_status
      assert_not article.humanize_status_changed?
    end

    # 재실행하면 상태 전체를 새 결과로 바꾼다. 이전 실패의 error·stage 키가 남지 않아야 한다.
    test "재실행 결과로 이전 상태를 통째로 바꾼다" do
      article = articles(:ruby_article)

      capture_logs(:error) do
        HumanMonolithAgent.stub(:chat, failing_chat(Faraday::TimeoutError.new("x"))) { HumanizeService.new.call(article) }
      end

      assert_equal "failed", article.reload.humanize_status["outcome"]

      run_humanize_with(article, full_humanize_response)

      assert_equal %w[at dropped outcome], article.reload.humanize_status.keys.sort
      assert_not_includes Article.humanize_not_applied, article

      capture_logs(:info) { run_humanize_with(article, llm_message({ "summary_body" => "x", "over_polish_aborted" => true })) }

      assert_equal({ "outcome" => "skipped", "reason" => "humanize_aborted" }, article.reload.humanize_status.except("at"))
      assert_includes Article.humanize_not_applied, article
    end
  end
end
