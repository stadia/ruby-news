# This migration comes from fedipub (originally 20260924090802)
class AddSharedInboxUrlToFedipubActors < ActiveRecord::Migration[7.2]
  # The fork already added this column before the table was renamed to fedipub_actors.
  def up
    add_column :fedipub_actors, :shared_inbox_url, :string, if_not_exists: true
  end

  def down
    # Leave the original column and its values in place when rolling back this version.
  end
end
