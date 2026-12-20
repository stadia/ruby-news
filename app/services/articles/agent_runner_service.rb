# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

# ArticleAgentsService 파이프라인의 한국어 요약·메타데이터 생성 단계.
# ArticleAgent 응답을 구조화해 태그·요약을 반영하고, 빈 응답이나 비-Hash 응답이면 기사를 폐기한다.
module Articles
  class AgentRunnerService < OperationService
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

    #: (Article article, Hash[String, untyped] content) -> Dry::Monads::Result
    def persist_article(article, content)
      apply_tags(article, content)
      normalize_summary_body(content)
      # 요약이 바뀌면 Article이 같은 저장에서 humanize_status를 대기(pending)로 되돌린다.
      article.update!(content)

      Success(article)
    end

    #: (Article article, Hash[String, untyped] content) -> void
    def apply_tags(article, content)
      return unless content["tags"].present?

      tags = Array(content.delete("tags")).filter_map do |tag|
        next unless tag.is_a?(String) || tag.is_a?(Symbol)

        tag.to_s.downcase.strip.presence
      end.uniq
      return if tags.empty?

      article.tag_list.add(*tags)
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
