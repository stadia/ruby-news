# typed: false
# frozen_string_literal: true

# 읽기 전용 세션(운영 평가 스크립트, 읽기 복제본)에서도 ::pdb.alias(...) 캐스트가
# paradedb._typmod_cache에 INSERT하지 않도록 검색에서 쓰는 별칭 typmod를 미리 등록한다.
class RegisterParadedbSearchTypmods < ActiveRecord::Migration[8.1]
  FIELDS = %w[title title_ko title_ja search_key_text search_detail_text body].freeze
  SUFFIXES = %w[code gram].freeze

  def up
    FIELDS.each do |field|
      SUFFIXES.each do |suffix|
        execute "SELECT ''::pdb.alias('#{field}_#{suffix}')"
      end
    end
  end

  def down
    # _typmod_cache 항목은 쿼리 시 자동 재생성되는 캐시이므로 되돌리지 않는다.
  end
end
