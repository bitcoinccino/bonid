# The wallet QR rotates its token every 60 seconds. The token it replaced
# stays valid for a short grace period so a scan taken right as the QR
# refreshes still resolves. Also indexes the token lookups every scan does.
class AddPreviousVerificationTokenToIdentitySubmissions < ActiveRecord::Migration[8.0]
  def change
    add_column :identity_submissions, :previous_verification_token, :string
    add_column :identity_submissions, :previous_verification_token_expires_at, :datetime

    add_index :identity_submissions, :verification_token
    add_index :identity_submissions, :previous_verification_token
  end
end
