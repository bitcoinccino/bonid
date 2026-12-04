# frozen_string_literal: true

# Addresses outside Haiti (first the US: street, apt, city, state, ZIP).
# The Haitian communal section is only required for addresses in Haiti
# (Address validates that), so the column can be empty for the rest.
class AddUsAddressFieldsToAddresses < ActiveRecord::Migration[8.0]
  def change
    change_column_null :addresses, :communal_section_id, true
    add_column :addresses, :street_address_2, :string # apartment / suite / unit
    add_column :addresses, :city, :string
    add_column :addresses, :state, :string            # US: two-letter code (FL, NY, DC, PR); elsewhere free text
  end
end
