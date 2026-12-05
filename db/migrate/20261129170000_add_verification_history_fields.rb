# frozen_string_literal: true

# Partner "Verifications" = one history of every identity check, Portal and
# API (VerificationHistory). API rows need the BonID and the credits charged
# per request; the indexes keep the history's UNION ALL fast per partner.
class AddVerificationHistoryFields < ActiveRecord::Migration[8.0]
  def change
    add_column :partner_api_logs, :bonid, :string
    add_column :partner_api_logs, :credits_charged, :decimal, precision: 10, scale: 2

    add_index :partner_api_logs, %i[partner_id requested_at]
    add_index :qr_scans, %i[partner_id scanned_at]
    add_index :partner_audit_logs, %i[partner_id event created_at]
  end
end
