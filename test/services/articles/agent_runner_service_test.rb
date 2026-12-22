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

    test "대소문자만 다른 tag는 하나로 합친다" do
      article = ArticleStub.new

      ArticleAgent.stub(:new, AgentStub.new(llm_message({ tags: [ "Ruby", "ruby" ] }, "stop"))) do
        AgentRunnerService.new.call(article:, prompt: "prompt")
      end

      assert_equal [ "ruby" ], article.tag_list.added
    end

    test "summary_body가 없으면 키를 만들지 않고 blank면 그대로 넘긴다" do
      [ { "title_ko" => "제목" }, { "summary_body" => nil }, { "summary_body" => " " } ].each do |payload|
        article = ArticleStub.new

        ArticleAgent.stub(:new, AgentStub.new(llm_message(payload, "stop"))) do
          assert_predicate AgentRunnerService.new.call(article:, prompt: "prompt"), :success?
        end
        assert_equal payload, article.updated_content
      end
    end

    test "summary_body의 escape된 \\r을 정규화한다" do
      article = ArticleStub.new

      ArticleAgent.stub(:new, AgentStub.new(llm_message({ summary_body: 'a\r\nb' }, "stop"))) do
        AgentRunnerService.new.call(article:, prompt: "prompt")
      end

      assert_equal "a\r\nb", article.updated_content["summary_body"]
    end

    # 개행을 먼저 바꾸므로 백슬래시 두 개 뒤의 n도 개행이 되고 백슬래시 하나가 남는다.
    test "summary_body는 개행을 먼저 바꾼 뒤 이중 백슬래시를 줄인다" do
      article = ArticleStub.new

      ArticleAgent.stub(:new, AgentStub.new(llm_message({ summary_body: 'a\\\\nb c\\\\d' }, "stop"))) do
        AgentRunnerService.new.call(article:, prompt: "prompt")
      end

      assert_equal "a\\\nb c\\d", article.updated_content["summary_body"]
    end

    # 아래부터는 실제 Article로 저장·폐기·되돌리기까지 확인한다.
    def run_service(article, message)
      ArticleAgent.stub(:new, AgentStub.new(message)) do
        AgentRunnerService.new.call(article:, prompt: "prompt")
      end
    end

    test "스키마의 모든 요약·관련 여부 컬럼(title_ko, summary_key, summary_detail, summary_body, is_related)을 저장한다" do
      article = articles(:ruby_article)
      payload = {
        title_ko: "루비 4.0 출시",
        summary_key: [ "핵심 1", "핵심 2", "핵심 3" ],
        summary_detail: { "introduction" => "서론 내용", "conclusion" => "결론 내용" },
        summary_body: "본문 요약",
        is_related: true
      }

      assert_predicate run_service(article, llm_message(payload, "stop")), :success?

      saved = Article.find(article.id)

      assert_equal "루비 4.0 출시", saved.title_ko
      assert_equal [ "핵심 1", "핵심 2", "핵심 3" ], saved.summary_key
      assert_equal({ "introduction" => "서론 내용", "conclusion" => "결론 내용" }, saved.summary_detail)
      assert_equal "본문 요약", saved.summary_body
      assert saved.is_related
    end

    test "스키마에 없는 키는 경고 로그를 남기고 컬럼을 덮어쓰지 않는다" do
      article = articles(:ruby_article)
      original_url = article.url
      message = llm_message({ title_ko: "새 제목", url: "https://evil.example/x", deleted_at: "2020-01-01", unknown: 1 }, "stop")

      warnings = capture_logs(:warn) do
        assert_predicate run_service(article, message), :success?
      end

      article.reload

      assert_equal "새 제목", article.title_ko
      assert_equal original_url, article.url
      refute_predicate article, :discarded?
      assert_logged warnings, "Ignored unexpected agent response keys", "url", "deleted_at", "unknown"
    end

    {
      "error 키만 있는 Hash" => { "error" => "rate_limited" },
      "중첩된 article 키" => { "article" => { "title_ko" => "제목" } },
      "camelCase 키" => { "titleKo" => "제목" },
      "빈 Hash" => {}
    }.each do |name, payload|
      test "스키마 키가 하나도 없는 #{name} 응답이면 기사를 폐기하지 않고 Failure를 반환한다" do
        article = articles(:ruby_article)
        article.update!(tag_list: [ "existing" ])
        original_title = article.title_ko

        warnings = capture_logs(:warn) do
          result = run_service(article, llm_message(payload, "stop"))

          assert_predicate result, :failure?
          assert_equal :invalid_agent_response, result.failure
        end

        saved = Article.find(article.id)

        refute_predicate saved, :discarded?
        assert_equal original_title, saved.title_ko
        assert_equal [ "existing" ], saved.tag_list
        assert_logged warnings, "no recognized schema keys"
      end
    end

    test "tags 없는 응답에서 update!가 실패하면 예외를 전파하고 속성을 되돌린다" do
      article = articles(:ruby_article)
      original_title = article.title_ko
      article.update_column(:origin_url, "")
      message = llm_message({ title_ko: "새 제목" }, "stop")

      assert_raises(ActiveRecord::RecordInvalid) { run_service(article, message) }

      assert_equal original_title, article.title_ko
      refute_predicate article, :changed?
    end

    test "update!가 실패하면 예외를 전파하고 메모리에 남은 속성과 tag_list를 되돌린다" do
      article = articles(:ruby_article)
      article.update!(tag_list: [ "existing" ])
      original_title = article.title_ko
      # 요약과 무관하게 레코드 자체가 검증을 통과하지 못하는 상태로 만든다.
      article.update_column(:origin_url, "")
      message = llm_message({ title_ko: "새 제목", summary_body: "새 요약", tags: [ "added" ] }, "stop")

      assert_raises(ActiveRecord::RecordInvalid) { run_service(article, message) }

      assert_equal original_title, article.title_ko
      assert_equal [ "existing" ], article.tag_list
      refute_predicate article, :changed?
      assert_equal [ "existing" ], Article.find(article.id).tag_list
    end

    test "tags를 실제로 저장하고 기존 tag는 유지한다" do
      article = articles(:ruby_article)
      article.update!(tag_list: [ "existing" ])

      assert_predicate run_service(article, llm_message({ tags: [ "Ruby", "ruby", "Rails" ] }, "stop")), :success?

      assert_equal %w[existing rails ruby], Article.find(article.id).tag_list.sort
    end

    { "빈 배열" => [], "전부 무효한 배열" => [ nil, " ", { a: 1 } ], "빈 문자열" => "" }.each do |name, tags|
      test "tags가 #{name}이면 기존 tag를 그대로 둔다" do
        article = articles(:ruby_article)
        article.update!(tag_list: [ "existing" ])
        article = Article.find(article.id) # tag_list 캐시가 없는 상태

        assert_predicate run_service(article, llm_message({ title_ko: "새 제목", tags: }, "stop")), :success?

        saved = Article.find(article.id)

        assert_equal [ "existing" ], saved.tag_list
        assert_equal "새 제목", saved.title_ko
      end
    end

    { "빈 응답" => nil, "Hash가 아닌 응답" => [ "ruby" ].to_json }.each do |name, content|
      test "#{name}이면 실제 기사를 폐기하고 tag_list를 바꾸지 않는다" do
        article = articles(:ruby_article)
        article.update!(tag_list: [ "existing" ])

        assert_predicate run_service(article, raw_message(content, "stop")), :failure?

        assert_equal [ "existing" ], article.tag_list
        saved = Article.find(article.id)

        assert_predicate saved, :discarded?
        assert_equal [ "existing" ], saved.tag_list
      end
    end

    # 유효한 태그가 없는 응답이 tag_list 캐시를 만들면 저장할 때 다른 실행이 추가한 태그를 지운다.
    {
      "tags 키 없음" => { title_ko: "새 제목" },
      "공백만 있는 tags 배열" => { title_ko: "새 제목", tags: [ " " ] },
      "전부 무효한 tags 배열" => { title_ko: "새 제목", tags: [ "", nil, 1, { a: 1 } ] }
    }.each do |name, payload|
      test "#{name} 응답은 그 사이 다른 실행이 추가한 tag를 지우지 않는다" do
        article = Article.find(articles(:ruby_article).id)
        article.define_singleton_method(:update!) do |attributes|
          Article.find(id).update!(tag_list: [ "concurrent" ])
          super(attributes)
        end

        assert_predicate run_service(article, llm_message(payload, "stop")), :success?

        assert_equal [ "concurrent" ], Article.find(article.id).tag_list
      end
    end
  end
end
