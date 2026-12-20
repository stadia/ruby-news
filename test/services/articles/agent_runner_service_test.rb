# frozen_string_literal: true

require "test_helper"

# 요약·메타데이터 생성 서비스(Articles::AgentRunnerService) 단위 테스트. 실제 Article에서
# 요약이 바뀔 때 humanize_status가 pending으로 돌아가는지는 test/services/article_agents_service_test.rb가 맡는다.
module Articles
  class AgentRunnerServiceTest < ActiveSupport::TestCase
    SiteStub = Struct.new(:client)

    class TagListStub
      attr_reader :added

      def initialize
        @added = []
      end

      def add(*tags)
        @added.concat(tags)
      end
    end

    class ArticleStub
      attr_reader :id, :tag_list, :site, :updated_content
      attr_accessor :discarded

      def initialize(site_client: "rss")
        @id = 123
        @tag_list = TagListStub.new
        @site = SiteStub.new(site_client)
        @discarded = false
      end

      def update!(attrs)
        @updated_content = attrs
      end

      def discard!
        @discarded = true
      end
    end

    # ruby_llm 2.0의 스키마 응답은 content에 JSON 문자열, parsed에 Hash를 담는다.
    # 실제 Message를 써야 content/parsed 계약이 바뀌었을 때 테스트가 잡아낸다.
    def llm_message(payload, finish_reason)
      RubyLLM::Message.new(role: :assistant, content: payload&.to_json, finish_reason:)
    end

    # 모델이 스키마를 어기고 JSON이 아닌 텍스트나 Hash가 아닌 JSON을 돌려준 경우.
    def raw_message(content, finish_reason)
      RubyLLM::Message.new(role: :assistant, content:, finish_reason:)
    end

    def assert_logged(messages, *fragments)
      assert messages.any? { |message| fragments.all? { message.include?(it) } }, "#{fragments} 로그가 없다: #{messages}"
    end

    # 서비스의 logger(OperationService#logger)가 Rails.logger를 돌려주므로 해당 레벨 메서드를 스텁해 메시지를 모은다.
    def capture_logs(level)
      messages = []
      Rails.logger.stub(level, ->(message = nil, *_rest, &block) { messages << (message || block&.call).to_s }) { yield }
      messages
    end

    class AgentStub
      def initialize(message)
        @message = message
      end

      def ask(_prompt)
        @message
      end
    end

    test "서비스는 OperationService를 상속한다" do
      assert_kind_of OperationService, AgentRunnerService.new
    end

    test "문자열 tags도 안전하게 처리한다" do
      article = ArticleStub.new
      message = llm_message({ tags: "Ruby", summary_body: "body" }, "stop")

      ArticleAgent.stub(:new, AgentStub.new(message)) do
        result = AgentRunnerService.new.call(article:, prompt: "prompt")

        assert_predicate result, :success?
        assert_equal article, result.value!
      end

      assert_equal [ "ruby" ], article.tag_list.added
      assert_equal({ "summary_body" => "body" }, article.updated_content)
      refute article.discarded
    end

    test "blank 또는 비문자열 tags는 무시하고 유효한 tag만 추가한다" do
      article = ArticleStub.new
      message = llm_message({ tags: [ "Ruby", nil, " ", "Rails", { bad: true } ], summary_body: "body" }, "stop")

      ArticleAgent.stub(:new, AgentStub.new(message)) do
        result = AgentRunnerService.new.call(article:, prompt: "prompt")

        assert_predicate result, :success?
        assert_equal article, result.value!
      end

      assert_equal %w[ruby rails], article.tag_list.added
      assert_equal({ "summary_body" => "body" }, article.updated_content)
      refute article.discarded
    end

    test "escape된 summary_body의 개행/따옴표를 실제 문자로 정규화한다" do
      article = ArticleStub.new
      message = llm_message({ summary_body: '첫 줄\n둘째 줄\t탭 \"인용\"' }, "stop")

      ArticleAgent.stub(:new, AgentStub.new(message)) do
        result = AgentRunnerService.new.call(article:, prompt: "prompt")

        assert_predicate result, :success?
        assert_equal article, result.value!
      end

      assert_equal({ "summary_body" => "첫 줄\n둘째 줄\t탭 \"인용\"" }, article.updated_content)
    end

    # 폐기 사유가 남도록 finish_reason과 함께 경고 로그를 남긴다.
    test "content가 비어 있으면 기사를 discard하고 finish_reason으로 Failure를 반환한다" do
      article = ArticleStub.new
      message = llm_message(nil, "length")

      warnings = capture_logs(:warn) do
        ArticleAgent.stub(:new, AgentStub.new(message)) do
          result = AgentRunnerService.new.call(article:, prompt: "prompt")

          assert_predicate result, :failure?
          assert_equal :length, result.failure
        end
      end

      assert article.discarded
      assert_nil article.updated_content
      assert_logged warnings, "Empty agent response for article 123", "length"
    end

    test "finish_reason 없이 content가 비어 있으면 :empty_agent_response로 Failure를 반환한다" do
      article = ArticleStub.new

      capture_logs(:warn) do
        ArticleAgent.stub(:new, AgentStub.new(llm_message(nil, nil))) do
          assert_equal :empty_agent_response, AgentRunnerService.new.call(article:, prompt: "prompt").failure
        end
      end

      assert article.discarded
    end

    # 스키마 강제 에이전트라도 모델이 JSON이 아닌 텍스트를 돌려주는 등 규칙을 어길 수 있다.
    # (코드펜스로 감싼 JSON은 Articles::AgentResponse.structured가 풀어 준다.)
    # 이때 예외를 그대로 던지면 ArticleAgentsService#call의 step이 못 잡아 파이프라인
    # 전체가 미처리 예외로 죽는다(article discard·이후 단계 모두 건너뜀).
    test "content가 JSON이 아니면 예외 대신 기사를 discard하고 Failure를 반환한다" do
      article = ArticleStub.new
      message = raw_message("tags: ruby", "stop")

      ArticleAgent.stub(:new, AgentStub.new(message)) do
        result = AgentRunnerService.new.call(article:, prompt: "prompt")

        assert_predicate result, :failure?
        assert_equal :invalid_agent_response, result.failure
      end

      assert article.discarded
      assert_nil article.updated_content
    end

    test "content가 JSON 배열처럼 Hash가 아니면 예외 대신 기사를 discard하고 Failure를 반환한다" do
      article = ArticleStub.new
      message = raw_message([ "tags", "ruby" ].to_json, "stop")

      ArticleAgent.stub(:new, AgentStub.new(message)) do
        result = AgentRunnerService.new.call(article:, prompt: "prompt")

        assert_predicate result, :failure?
        assert_equal :invalid_agent_response, result.failure
      end

      assert article.discarded
      assert_nil article.updated_content
    end
  end
end
