# This migration comes from fedipub (originally 20261203000000)
class AddFederatedUrlToFedipubActivities < ActiveRecord::Migration[7.2]
  # This fork already added the column, with a unique index (AddFederatedUrlToFederailsActivities)
  def change
    return if column_exists?(:fedipub_activities, :federated_url)

    add_column :fedipub_activities, :federated_url, :string
    add_index :fedipub_activities, :federated_url
  end
end
