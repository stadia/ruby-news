# typed: false
# frozen_string_literal: true
# rbs_inline: enabled

require "test_helper"

class FedipubApprovalStampTest < ActiveSupport::TestCase
  test "승인 스탬프의 UUID는 모델 검증을 건너뛰어도 중복될 수 없다" do
    article = articles(:ruby_article)
    attributes = {
      uuid: SecureRandom.uuid,
      approval_type: "QuoteAuthorization",
      interacting_object_url: "https://example.test/posts/first",
      interaction_target_type: "Article",
      interaction_target_id: article.id,
      fedipub_actor_id: fedipub_actors(:john_actor).id
    }
    Fedipub::ApprovalStamp.insert_all!([ attributes ])

    assert_raises(ActiveRecord::RecordNotUnique) do
      Fedipub::ApprovalStamp.transaction(requires_new: true) do
        Fedipub::ApprovalStamp.insert_all!([ attributes.merge(interacting_object_url: "https://example.test/posts/second") ])
      end
    end
  end
end
