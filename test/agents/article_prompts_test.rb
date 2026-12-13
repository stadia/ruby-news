# frozen_string_literal: true

require "test_helper"
require "digest"

class ArticlePromptsTest < ActiveSupport::TestCase
  PROMPTS = {
    ArticleAgent => {
      file: "article_agent.md",
      sha256: "a01afe90513a9bb79b9209a7150c1ddae315c4f2b4d0c6b7c6d5a78f2d0795e3",
      schema_key: "title_ko"
    },
    ArticleJapaneseAgent => {
      file: "article_japanese_agent.md",
      sha256: "705045904ee5875f46ae9002cbb080a765d0eb2730e1e846d78327982f05064d",
      schema_key: "title_ja"
    }
  }.freeze

  setup do
    @context = RubyLLM.context do |config|
      config.openai_api_key = "test-key"
      config.ollama_cloud_api_key = "test-key"
    end
  end

  PROMPTS.each do |agent_class, config|
    test "#{agent_class} 기본 시스템 지시문은 고정한 파일 내용과 바이트까지 동일하다" do
      path = Rails.root.join("config/prompts", config.fetch(:file))
      source = File.binread(path)

      # 기본 지시문의 SHA-256 고정값. 줄 앞 공백, 빈 줄, 마지막 개행까지 바뀌면 실패한다.
      # 프롬프트를 의도적으로 고치면 이 값도 함께 갱신한다.
      assert_equal config.fetch(:sha256), Digest::SHA256.hexdigest(source)
      assert_equal [ source.force_encoding(Encoding::UTF_8) ], system_instructions(agent_class.new(context: @context))
    end

    test "#{agent_class}는 호출마다 대체 프롬프트를 격리하고 기본값을 유지한다" do
      default_before = agent_class.new(context: @context)
      service_a_prompt = +"  Service A instructions  \n\n"
      service_a = agent_class.new(context: @context, system_prompt: service_a_prompt)
      service_b = agent_class.new(context: @context, system_prompt: "Service B instructions\n")
      default_after = agent_class.new(context: @context)

      baseline = Rails.root.join("config/prompts", config.fetch(:file)).read(encoding: Encoding::UTF_8)

      assert_equal [ baseline ], system_instructions(default_before)
      assert_equal [ service_a_prompt ], system_instructions(service_a)
      assert_equal [ "Service B instructions\n" ], system_instructions(service_b)
      assert_equal [ baseline ], system_instructions(default_after)

      # 호출자의 원본 문자열을 수정해도 이미 생성한 채팅에는 반영되지 않는다.
      service_a_prompt.replace("mutated")

      assert_equal [ "  Service A instructions  \n\n" ], system_instructions(service_a)
    end

    test "#{agent_class} 대체 프롬프트는 모델, 도구, 출력 스키마를 변경하지 않는다" do
      default = agent_class.new(context: @context).chat
      customized = agent_class.new(context: @context, system_prompt: "Custom\n").chat

      assert_equal "gpt-6.1-terra", default.model_id
      assert_equal default.model_id, customized.model_id
      assert_equal %i[get_existing_tags search_related_articles validate_slug], default.tools.keys.sort
      assert_equal default.tools.keys.sort, customized.tools.keys.sort
      assert_equal default.schema, customized.schema
      assert_includes customized.schema.to_json, config.fetch(:schema_key)
    end

    test "#{agent_class}는 빈 문자열이나 잘못된 대체 지시문을 거부한다" do
      [ "", " \n ", "\u3000", false, 12 ].each do |invalid|
        error = assert_raises(ArgumentError) { agent_class.new(context: @context, system_prompt: invalid) }
        assert_match(/non-blank String/, error.message)
      end
    end

    test "#{agent_class}는 비어 있는 기본 프롬프트 파일도 거부한다" do
      Dir.mktmpdir do |dir|
        root = Pathname(dir)
        root.join("config/prompts").mkpath
        root.join("config/prompts", config.fetch(:file)).write(" \n")

        error = Rails.stub(:root, root) { assert_raises(ArgumentError) { agent_class.new(context: @context) } }

        assert_match(/non-blank String/, error.message)
      end
    end

    test "#{agent_class}에 system_prompt: nil을 주면 기본 파일을 쓴다" do
      baseline = Rails.root.join("config/prompts", config.fetch(:file)).read(encoding: Encoding::UTF_8)

      assert_equal [ baseline ], system_instructions(agent_class.new(context: @context, system_prompt: nil))
    end
  end

  private

  def system_instructions(agent)
    agent.chat.messages.select { |message| message.role == :system }.map(&:content)
  end
end
