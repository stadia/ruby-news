# frozen_string_literal: true

require "test_helper"

class ArticleJobTest < ActiveSupport::TestCase
  test "기사 ArticleAgentsService에 기사를 넘긴다" do
    article = articles(:ruby_article)
    called_article = nil
    fake_service = Object.new
    fake_service.define_singleton_method(:call) do |record|
      called_article = record
    end

    ArticleAgentsService.stub(:new, -> { fake_service }) do
      ArticleJob.perform_now(article.id)
    end

    assert_equal article, called_article
  end
end
