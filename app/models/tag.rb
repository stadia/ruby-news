# typed: true
# frozen_string_literal: true
# rbs_inline: enabled

class Tag < ActsAsTaggableOn::Tag
  scope :confirmed, -> { where(is_confirmed: true) }

  scope :unconfirmed, -> { where(is_confirmed: false) }

  # 목록 화면 사이드바: 많이 쓰인 확정 태그 20개.
  scope :for_sidebar, -> { confirmed.order(taggings_count: :desc, name: :asc).limit(20) }
end
