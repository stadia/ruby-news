# frozen_string_literal: true

require "test_helper"
require "prism"

class PhlexRenderBlockLintTest < ActiveSupport::TestCase
  TARGET_GLOBS = %w[
    app/components/**/*.rb
    app/views/**/*.rb
    app/helpers/**/*.rb
  ].freeze

  SCOPE_NODES = [
    Prism::DefNode,
    Prism::ClassNode,
    Prism::ModuleNode,
    Prism::SingletonClassNode
  ].freeze

  test "Phlex render 호출에서 컴포넌트 .new에 블록이나 &를 직접 넘기지 않는다" do
    offenses = []

    TARGET_GLOBS.each do |glob|
      Dir.glob(Rails.root.join(glob)).sort.each do |file|
        source = File.read(file)
        relative_path = Pathname.new(file).relative_path_from(Rails.root)
        offenses.concat(find_offenses(source, relative_path))
      end
    end

    assert_empty offenses,
      "Phlex 3에서는 X.new에 넘긴 블록이 무시됩니다. render(X.new(...)) { ... } 또는 render(X.new(...), &) 형태로 작성하세요:\n#{offenses.join("\n")}"
  end

  test "괄호나 지역 변수를 경유한 .new 블록 전달도 탐지한다" do
    source = <<~RUBY
      class SampleView < Views::Base
        def view_template(&)
          render X.new { "direct" }
          render X.new(&)
          render((X.new { "parens" }))
          component = X.new { "var" }
          render component
          wrapped = (X.new { "var_parens" })
          render(wrapped)
        end
      end
    RUBY

    assert_equal [
      "sample.rb:3",
      "sample.rb:4",
      "sample.rb:5",
      "sample.rb:6",
      "sample.rb:8"
    ], find_offenses(source, "sample.rb")
  end

  test "정상적인 render 블록 전달과 재할당된 변수는 위반으로 보지 않는다" do
    source = <<~RUBY
      class ValidView < Views::Base
        def view_template(&)
          render(X.new) { "ok" }
          render(X.new, &)
          component = X.new
          render(component) { "ok" }
          reassigned = X.new { "ignored" }
          reassigned = X.new
          render reassigned
        end
      end
    RUBY

    assert_empty find_offenses(source, "valid.rb")
  end

  private

  def find_offenses(source, relative_path)
    result = Prism.parse(source)
    offenses = []
    walk(result.value, relative_path, {}, offenses)
    offenses
  end

  def walk(node, relative_path, env, offenses)
    return unless node

    case node
    when *SCOPE_NODES
      child_env = {}
      node.compact_child_nodes.each { |child| walk(child, relative_path, child_env, offenses) }
    when Prism::BlockNode, Prism::LambdaNode
      child_env = env.dup
      node.compact_child_nodes.each { |child| walk(child, relative_path, child_env, offenses) }
    when Prism::LocalVariableWriteNode
      walk(node.value, relative_path, env, offenses)
      offending = resolve_offending_new(node.value, env)
      if offending
        env[node.name] = offending
      else
        env.delete(node.name)
      end
    when Prism::CallNode
      if node.name == :render
        first_arg = node.arguments&.arguments&.first
        if (offending = resolve_offending_new(first_arg, env))
          offenses << "#{relative_path}:#{offending.location.start_line}"
        end
      end
      node.compact_child_nodes.each { |child| walk(child, relative_path, env, offenses) }
    else
      node.compact_child_nodes.each { |child| walk(child, relative_path, env, offenses) }
    end
  end

  def resolve_offending_new(node, env)
    unwrapped = unwrap_parens(node)
    return env[unwrapped.name] if unwrapped.is_a?(Prism::LocalVariableReadNode)

    new_call_with_block?(unwrapped) ? unwrapped : nil
  end

  def unwrap_parens(node)
    current = node
    while current.is_a?(Prism::ParenthesesNode)
      body = current.body
      break unless body.is_a?(Prism::StatementsNode) && body.body.size == 1

      current = body.body.first
    end
    current
  end

  def new_call_with_block?(node)
    return false unless node.is_a?(Prism::CallNode) && node.name == :new

    has_block_arg = node.arguments&.arguments&.any? { |arg| arg.is_a?(Prism::BlockArgumentNode) }
    !node.block.nil? || has_block_arg
  end
end
