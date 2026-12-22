# frozen_string_literal: true

require "test_helper"
require "prism"

class PhlexRenderBlockLintTest < ActiveSupport::TestCase
  TARGET_GLOBS = %w[
    app/components/**/*.rb
    app/views/**/*.rb
    app/helpers/**/*.rb
  ].freeze

  test "Phlex render 호출에서 컴포넌트 .new에 블록이나 &를 직접 넘기지 않는다" do
    offenses = []

    TARGET_GLOBS.each do |glob|
      Dir.glob(Rails.root.join(glob)).sort.each do |file|
        source = File.read(file)
        result = Prism.parse(source)
        relative_path = Pathname.new(file).relative_path_from(Rails.root)

        collect_offenses(result.value, relative_path, offenses)
      end
    end

    assert_empty offenses,
      "Phlex 3에서는 X.new에 넘긴 블록이 무시됩니다. render(X.new(...)) { ... } 또는 render(X.new(...), &) 형태로 작성하세요:\n#{offenses.join("\n")}"
  end

  private

  def collect_offenses(root, relative_path, offenses)
    queue = [ root ]
    while (node = queue.shift)
      if node.is_a?(Prism::CallNode) && node.name == :render
        first_arg = node.arguments&.arguments&.first
        if new_call_with_block?(first_arg)
          offenses << "#{relative_path}:#{first_arg.location.start_line}"
        end
      end
      queue.concat(node.compact_child_nodes)
    end
  end

  def new_call_with_block?(node)
    return false unless node.is_a?(Prism::CallNode) && node.name == :new

    has_block_arg = node.arguments&.arguments&.any? { |arg| arg.is_a?(Prism::BlockArgumentNode) }
    !node.block.nil? || has_block_arg
  end
end
