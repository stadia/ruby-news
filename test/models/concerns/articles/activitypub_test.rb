# frozen_string_literal: true

require "test_helper"

# Articles::Activitypub의 연합 활동 생성 규칙. discard·undiscard·삭제 요청 콜백의 흐름은
# test/models/article_test.rb가 기사 수명주기로 확인한다.
class Articles::ActivitypubTest < ActiveSupport::TestCase
  setup do
    @article = articles(:ruby_article)
  end

  def activities(action)
    Fedipub::Activity.where(entity: @article, action:)
  end

  # 핸들러를 Article에서 옮겼으므로 super가 fedipub 구현으로 이어지는 해석 순서를 고정한다.
  test "create_fedipub_activity는 Articles::Activitypub이 가로채고 super는 Fedipub::DataEntity로 간다" do
    method = Article.instance_method(:create_fedipub_activity)

    assert_equal Articles::Activitypub, method.owner
    assert_equal Fedipub::DataEntity, method.super_method.owner
  end

  test "Create가 없는 기사의 Update는 Create로 보낸다" do
    activities("Create").delete_all

    assert_difference -> { activities("Create").count }, 1 do
      assert_no_difference -> { activities("Update").count } do
        @article.send(:create_fedipub_activity, "Update")
      end
    end
  end

  test "이미 Create를 보낸 기사의 Update는 다시 보내지 않는다" do
    @article.send(:create_fedipub_activity, "Update") unless activities("Create").exists?

    assert_predicate activities("Create"), :exists?
    assert_no_difference -> { Fedipub::Activity.where(entity: @article).count } do
      @article.send(:create_fedipub_activity, "Update")
    end
  end

  test "보낼 actor가 없으면 활동을 만들지 않는다" do
    @article.stub(:fedipub_actor, nil) do
      @article.stub(:bot_user, nil) do
        assert_no_difference -> { Fedipub::Activity.count } do
          @article.send(:create_fedipub_activity, "Delete")
        end
      end
    end
  end
end
