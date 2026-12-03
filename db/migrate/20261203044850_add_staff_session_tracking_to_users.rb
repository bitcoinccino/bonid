# frozen_string_literal: true

# Team page session visibility and resets:
#   signed_out_at          — last explicit sign-out from the Partner Portal or
#                            Agent portal ("Signed out · 1h ago")
#   staff_session_version  — bumped on role change, suspension or removal so
#                            open portal sessions end on their next request
#                            (separate from session_version, which is the
#                            citizen's "sign out everywhere")
class AddStaffSessionTrackingToUsers < ActiveRecord::Migration[8.0]
  def change
    add_column :users, :signed_out_at, :datetime
    add_column :users, :staff_session_version, :integer, default: 0, null: false
  end
end
