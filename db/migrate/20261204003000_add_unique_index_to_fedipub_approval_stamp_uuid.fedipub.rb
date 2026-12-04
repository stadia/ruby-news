# This migration comes from fedipub (originally 20261204003000)
class AddUniqueIndexToFedipubApprovalStampUuid < ActiveRecord::Migration[7.2]
  def change
    add_index :fedipub_approval_stamps, :uuid, unique: true
  end
end
