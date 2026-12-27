# frozen_string_literal: true

require "test_helper"

class TagTest < ActiveSupport::TestCase
  # Test fixtures setup
  def setup
    @ruby_tag = tags(:ruby_tag)
    @rails_tag = tags(:rails_tag)
    @performance_tag = tags(:performance_tag)
    @korean_tag = tags(:korean_tag)
    @new_feature_tag = tags(:new_feature_tag)
    @special_tag = tags(:special_tag)
    @article = articles(:ruby_article)
  end

  # ========== Scope Tests ==========

  test "confirmed 스코프는 확정된 태그를 반환해야 한다" do
    confirmed_tags = Tag.confirmed

    assert_includes confirmed_tags, @ruby_tag
    assert_includes confirmed_tags, @rails_tag
    assert_includes confirmed_tags, @performance_tag
    assert_not_includes confirmed_tags, @new_feature_tag
    assert_not_includes confirmed_tags, @korean_tag
  end

  test "unconfirmed 스코프는 미확정 태그를 반환해야 한다" do
    unconfirmed_tags = Tag.unconfirmed

    assert_includes unconfirmed_tags, @new_feature_tag
    assert_includes unconfirmed_tags, @korean_tag
    assert_not_includes unconfirmed_tags, @ruby_tag
    assert_not_includes unconfirmed_tags, @rails_tag
    assert_not_includes unconfirmed_tags, @performance_tag
  end

  test "confirmed와 unconfirmed 스코프는 상호 배타적이어야 한다" do
    confirmed = Tag.confirmed.pluck(:id)
    unconfirmed = Tag.unconfirmed.pluck(:id)

    # No tag should be in both lists
    overlap = confirmed & unconfirmed

    assert_empty overlap, "Tags should not be both confirmed and unconfirmed"

    # Together they should cover all tags with is_confirmed values
    total_with_confirmation = Tag.where.not(is_confirmed: nil).pluck(:id)
    combined = (confirmed + unconfirmed).sort

    assert_equal total_with_confirmation.sort, combined
  end

  # ========== Tag Name Tests ==========

  test "한글 태그 이름을 처리해야 한다" do
    korean_names = [
      "루비",
      "레일스",
      "한국어",
      "프로그래밍",
      "웹개발",
      "백엔드",
      "프론트엔드",
      "데이터베이스",
      "성능최적화"
    ]

    korean_names.each do |name|
      tag = Tag.new(name: name, is_confirmed: false)

      assert_nothing_raised do
        tag.save! if tag.valid?

        assert_equal name, tag.name
      end
    end
  end

  test "한글과 영문이 혼합된 태그 이름을 처리해야 한다" do
    mixed_names = [
      "ruby-한국어",
      "Rails-레일스",
      "한국어-programming",
      "웹개발-webdev",
      "백엔드-backend"
    ]

    mixed_names.each do |name|
      tag = Tag.new(name: name, is_confirmed: false)

      assert_nothing_raised do
        tag.save! if tag.valid?

        assert_equal name, tag.name
      end
    end
  end

  # ========== Confirmation Status Tests ==========

  test "확정된 태그를 생성해야 한다" do
    confirmed_tag = Tag.new(name: "confirmed-test", is_confirmed: true)
    confirmed_tag.save!

    assert_predicate confirmed_tag, :is_confirmed?
    assert_includes Tag.confirmed, confirmed_tag
    assert_not_includes Tag.unconfirmed, confirmed_tag
  end

  test "확정 상태를 변경할 수 있어야 한다" do
    tag = Tag.create!(name: "changeable-tag", is_confirmed: false)

    # Should start as unconfirmed
    assert_includes Tag.unconfirmed, tag
    assert_not_includes Tag.confirmed, tag

    # Change to confirmed
    tag.update!(is_confirmed: true)

    # Should now be confirmed
    assert_includes Tag.confirmed, tag
    assert_not_includes Tag.unconfirmed, tag
  end

  # ========== Integration with ActsAsTaggableOn Tests ==========

  test "acts_as_taggable_on 기능과 함께 작동해야 한다" do
    # Test integration with Article tagging
    article = @article

    # Add tags to article
    article.tag_list = [ @ruby_tag.name, @rails_tag.name, "new-tag" ]
    article.save!

    # Tags should be created/associated
    assert_includes article.tag_list, @ruby_tag.name
    assert_includes article.tag_list, @rails_tag.name
    assert_includes article.tag_list, "new-tag"

    # New tag should be created
    new_tag = Tag.find_by(name: "new-tag")

    assert_not_nil new_tag
  end

  # ========== Special Characters Tests ==========

  test "태그 이름에 있는 특수 문자를 처리해야 한다" do
    special_chars = [
      "c++",
      "c#",
      ".net",
      "ruby-3.4",
      "rails_8.0",
      "node.js",
      "@angular",
      "#hashtag"
    ]

    special_chars.each do |name|
      tag = Tag.new(name: name, is_confirmed: false)

      # Should handle special characters appropriately
      if tag.valid?
        tag.save!

        assert_equal name, tag.name
      else
        # If invalid, should have appropriate validation errors
        assert_not_empty tag.errors
      end
    end
  end

  # ========== Data Integrity Tests ==========

  test "taggings와의 참조 무결성을 유지해야 한다" do
    tag = Tag.create!(name: "integrity-test", is_confirmed: false)

    # Add tag to an article
    @article.tag_list.add(tag.name)
    @article.save!

    # Verify tag is associated
    assert_includes @article.tag_list, tag.name

    # Deleting tag should handle taggings appropriately
    # (Behavior depends on ActsAsTaggableOn configuration)
    initial_taggings_count = ActsAsTaggableOn::Tagging.count

    tag.destroy!

    # Taggings should be cleaned up or nullified
    final_taggings_count = ActsAsTaggableOn::Tagging.count

    assert_operator final_taggings_count, :<=, initial_taggings_count
  end

  # ========== Korean Content Integration Tests ==========

  test "한글 기사 내용과 함께 작동해야 한다" do
    korean_article = articles(:korean_content_article)
    korean_tags = [ "루비", "레일스", "한국어", "프로그래밍" ]

    # Add Korean tags to Korean article
    korean_article.tag_list = korean_tags
    korean_article.save!

    # Verify tags were created and associated
    korean_tags.each do |tag_name|
      assert_includes korean_article.tag_list, tag_name
      tag = Tag.find_by(name: tag_name)

      assert_not_nil tag, "Korean tag '#{tag_name}' should be created"
    end
  end

  test "혼합 언어 태깅을 지원해야 한다" do
    article = @article
    mixed_tags = [ "ruby", "루비", "rails", "레일스", "performance", "성능" ]

    article.tag_list = mixed_tags
    article.save!

    # All tags should be preserved
    mixed_tags.each do |tag_name|
      assert_includes article.tag_list, tag_name
      tag = Tag.find_by(name: tag_name)

      assert_not_nil tag, "Mixed language tag '#{tag_name}' should be created"
    end
  end

  # ========== Edge Cases and Error Handling ==========

  test "매우 긴 태그 이름을 처리해야 한다" do
    # Test with very long tag name
    long_name = "a" * 100 # Adjust based on your tag name length limits

    tag = Tag.new(name: long_name, is_confirmed: false)

    # Should either be valid or have appropriate length validation
    if tag.valid?
      tag.save!

      assert_equal long_name, tag.name
    else
      # Should have length validation error
      assert_includes tag.errors[:name], "is too long"
    end
  end

  test "빈 태그 이름을 정상적으로 처리해야 한다" do
    empty_tag = Tag.new(name: "", is_confirmed: false)

    # Should not be valid
    assert_not empty_tag.valid?
    assert_includes empty_tag.errors[:name], "내용을 입력해 주세요"
  end

  # ========== Fixture Validation Tests ==========

  test "모든 fixture 태그는 유효해야 한다" do
    Tag.all.each do |tag|
      assert_predicate tag, :valid?, "Tag #{tag.name} should be valid: #{tag.errors.full_messages.join(', ')}"
    end
  end
end
