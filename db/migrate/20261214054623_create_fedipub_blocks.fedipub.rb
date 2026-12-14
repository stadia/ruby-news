# This migration comes from fedipub (originally 20261127141703)
# This fork already has fedipub_blocks (CreateFederailsBlocks, then RenameForkTablesToFedipub), with a target_actor_id
# column. GitLab v0.12.0 creates the table in this migration; renaming the column instead keeps the version in step with
# GitLab's, and the column name in step with its code.
class CreateFedipubBlocks < ActiveRecord::Migration[7.2]
  def change
    rename_column :fedipub_blocks, :target_actor_id, :blocked_actor_id
  end
end
