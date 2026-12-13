# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class ArticleJapaneseAgent < RubyLLM::Agent
  model "gpt-6.1-terra", provider: :openai
  # temperature 0.2
  tools SearchRelatedArticles, GetExistingTags, ValidateSlug

  inputs :system_prompt

  instructions do
    override = respond_to?(:system_prompt) ? system_prompt : nil
    unless override.nil? || (override.is_a?(String) && !override.strip.empty?)
      raise ArgumentError, "system_prompt must be a non-blank String"
    end

    if override.nil?
      Rails.root.join("config/prompts/article_japanese_agent.md").read(encoding: Encoding::UTF_8)
    else
      override.dup.freeze
    end
  end

  schema ArticleJapaneseSchema
end
