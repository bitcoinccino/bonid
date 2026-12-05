# frozen_string_literal: true

# "Not a Match" in the partner and agent portals writes a FailedBonidLookup.
# It only had officer_id, so a partner's mismatch said nothing about which
# partner or which staff member reported it. Needed for cross-partner abuse
# detection and the repeated-mismatch alert.
class AddPartnerAttributionToFailedBonidLookups < ActiveRecord::Migration[8.0]
  def change
    add_reference :failed_bonid_lookups, :partner, null: true, foreign_key: true
    add_reference :failed_bonid_lookups, :reported_by, null: true, foreign_key: { to_table: :users }
    add_index :failed_bonid_lookups, %i[bonid reason created_at]
  end
end
