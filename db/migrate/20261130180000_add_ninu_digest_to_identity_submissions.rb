# frozen_string_literal: true

# The submission's NINU is encrypted, which made the varchar(10) column too
# short for the ciphertext (nothing had been written to it). Widen it, and
# add a keyed digest of the NINU so "one NINU, one person" can be checked
# without decrypting anything.
class AddNinuDigestToIdentitySubmissions < ActiveRecord::Migration[8.0]
  def up
    remove_index :identity_submissions, :ninu, if_exists: true
    change_column :identity_submissions, :ninu, :text
    add_column :identity_submissions, :ninu_digest, :string
    add_index :identity_submissions, :ninu_digest
  end

  def down
    remove_index :identity_submissions, :ninu_digest
    remove_column :identity_submissions, :ninu_digest
    change_column :identity_submissions, :ninu, :string, limit: 10
    add_index :identity_submissions, :ninu
  end
end
