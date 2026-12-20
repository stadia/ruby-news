# typed: false
# frozen_string_literal: true

class CreateArticleDailyViews < ActiveRecord::Migration[8.1]
  def change
    create_table :article_daily_views do |t|
      # 폐기 기사 정리(DiscardedArticleCleanupJob)는 delete_all이라 콜백 대신 FK가 조회수 행을 지운다.
      # 아래 복합 유니크 인덱스(article_id, host, viewed_on)가 article_id 단독 인덱스를 겸하므로 index: false다.
      t.references :article, null: false, index: false, foreign_key: { on_delete: :cascade }
      t.string :host, null: false
      t.date :viewed_on, null: false
      t.integer :views, null: false
      t.timestamps
    end
    add_index :article_daily_views, %i[article_id host viewed_on], unique: true
    add_index :article_daily_views, :viewed_on
  end
end
