# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class ArticleJapaneseAgent < RubyLLM::Agent
  model "gpt-6.1-terra", provider: :openai
  # temperature 0.2
  tools SearchRelatedArticles, GetExistingTags, ValidateSlug

  inputs :system_prompt

  instructions do
    override = try(:system_prompt)
    prompt = override.nil? ? Rails.root.join("config/prompts/article_japanese_agent.md").read(encoding: Encoding::UTF_8) : override
    # 빈 지시문은 RubyLLM이 조용히 건너뛰므로 기본 파일까지 함께 막는다.
    raise ArgumentError, "system_prompt must be a non-blank String" unless prompt.is_a?(String) && !prompt.blank?

    prompt.dup.freeze
  end

  schema ArticleJapaneseSchema
end
