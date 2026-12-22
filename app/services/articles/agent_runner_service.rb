# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# ArticleAgentsService 파이프라인의 한국어 요약·메타데이터 생성 단계.
# ArticleAgent 응답을 구조화해 태그·요약을 반영하고, 빈 응답이나 비-Hash 응답이면 기사를 폐기한다.
module Articles
  class AgentRunnerService < OperationService
    SCHEMA_KEYS = ArticleSchema.properties.keys.map(&:to_s).freeze
    # update!로 저장할 허용 키 목록. 스키마에 없는 키로 url·deleted_at 같은 다른 컬럼을 덮어쓰는 것을 막는다.
    # tags는 컬럼이 아니라 extract_tags 후 tag_list에 따로 반영한다.
    PERSISTED_KEYS = (SCHEMA_KEYS - %w[tags]).freeze

    #: (article: Article, prompt: String) -> Dry::Monads::Result
    def call(article:, prompt:)
      message = step ask_agent(article, prompt)
      content = step extract_content(article, message)
      step persist_article(article, content)
    end

    private

    #: (Article article, String prompt) -> Dry::Monads::Result
    def ask_agent(article, prompt)
      message = ArticleAgent.new.ask(prompt)
      logger.info "Response received for article id: #{article.id}"

      if message.content.blank?
        logger.warn "Empty agent response for article #{article.id}: finish_reason=#{message.finish_reason.inspect}"
        article.discard!
        return Failure(message.finish_reason || :empty_agent_response)
      end

      Success(message)
    end

    # ruby_llm 2.0부터 content는 JSON 문자열이고 스키마 응답 Hash는 parsed에 있다.
    # 모델이 코드펜스로 감싸거나 Hash가 아닌 JSON(배열 등)을 돌려줄 수 있어
    # AgentResponse.structured로 예외를 흡수하고 Hash가 아니면 실패로 처리한다.
    # 여기서 raise가 새면 ArticleAgentsService#call의 step이 못 잡아 파이프라인
    # 전체가 discard·후속 단계 없이 미처리 예외로 죽는다.
    #: (Article article, RubyLLM::Message message) -> Dry::Monads::Result
    def extract_content(article, message)
      content = Articles::AgentResponse.structured(message)
      unless content.is_a?(Hash)
        logger.warn "Agent response was not a Hash (#{content.class}) for article #{article.id}"
        article.discard!
        return Failure(:invalid_agent_response)
      end

      Success(content.deep_stringify_keys)
    end

    # 저장에 실패하면 메모리에 남은 변경을 되돌리고 예외는 그대로 올린다. 되돌리지 않으면 같은
    # 인스턴스의 이후 save가 함께 저장할 수 있다. tag_list는 restore_attributes 대상이 아니라 따로 되돌린다.
    # (단, 커밋 이후 after_commit 콜백에서 예외가 나면 DB에는 이미 저장된 상태에서 메모리의 tag_list만
    # 되돌아가므로 같은 인스턴스를 다시 저장하면 새 태그가 빠질 수 있다. 현재 호출부에는 후속 save가 없다.)
    #: (Article article, Hash[String, untyped] content) -> Dry::Monads::Result
    def persist_article(article, content)
      ignored_keys = content.keys - SCHEMA_KEYS
      if ignored_keys.any?
        logger.warn "Ignored unexpected agent response keys for article #{article.id}: #{ignored_keys.join(', ')}"
      end

      if (content.keys & SCHEMA_KEYS).empty?
        logger.warn "Agent response had no recognized schema keys for article #{article.id}: keys=#{content.keys.inspect}"
        return Failure(:invalid_agent_response)
      end

      tags = extract_tags(content)
      # tag_list는 읽기만 해도 캐시가 생겨 update!의 save_tags가 그 사이 다른 실행이 추가한 태그를 지울 수 있다.
      # 유효한 태그가 하나 이상 있을 때만 사본을 만들고 추가한다.
      if tags.any?
        previous_tags = article.tag_list.dup
        article.tag_list.add(*tags)
      end
      normalize_summary_body(content)
      # 요약이 바뀌면 Article이 같은 저장에서 humanize_status를 대기(pending)로 되돌린다.
      article.update!(content.slice(*PERSISTED_KEYS))

      Success(article)
    rescue StandardError
      article.restore_attributes
      article.tag_list.replace(previous_tags) if previous_tags
      raise
    end

    #: (Hash[String, untyped] content) -> Array[String]
    def extract_tags(content)
      Array(content["tags"]).filter_map do |tag|
        next unless tag.is_a?(String) || tag.is_a?(Symbol)

        tag.to_s.downcase.strip.presence
      end.uniq
    end

    #: (Hash[String, untyped] content) -> void
    def normalize_summary_body(content)
      body = content["summary_body"]
      return if body.blank?

      content["summary_body"] = body.to_s
        .gsub("\\n", "\n")
        .gsub("\\t", "\t")
        .gsub("\\r", "\r")
        .gsub("\\\\", "\\")
        .gsub('\"', '"')
    end
  end
end
