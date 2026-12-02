# Indexes for the BonID scan/lookup path (BonidLookupService):
#
# * identity_submissions (bonid, status): every signed-QR and full-BonID
#   lookup runs find_by(bonid:, status: :approved) — it had no index, so each
#   scan read the whole table.
# * Trigram GIN on identity_submissions.bonid and visitor_submissions.bonid:
#   the typed 6-character lookup matches the END of the BonID
#   (bonid LIKE '%697XDS', '%-P-123456', '%-1990-%'). A leading wildcard
#   can't use a B-tree; a pg_trgm index serves it as is (pg_trgm is already
#   enabled), so the lookup queries don't change.
#
# Built CONCURRENTLY so production tables stay writable during the build.
class AddBonidLookupIndexes < ActiveRecord::Migration[8.0]
  disable_ddl_transaction!

  def change
    enable_extension "pg_trgm" unless extension_enabled?("pg_trgm")

    add_index :identity_submissions, %i[bonid status],
              algorithm: :concurrently, if_not_exists: true

    add_index :identity_submissions, :bonid,
              using: :gin, opclass: :gin_trgm_ops,
              name: "index_identity_submissions_on_bonid_trgm",
              algorithm: :concurrently, if_not_exists: true

    add_index :visitor_submissions, :bonid,
              using: :gin, opclass: :gin_trgm_ops,
              name: "index_visitor_submissions_on_bonid_trgm",
              algorithm: :concurrently, if_not_exists: true
  end
end
