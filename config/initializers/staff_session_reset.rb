# frozen_string_literal: true

# Partner Portal sessions remember the User#staff_session_version they were
# issued under. Team → change role / suspend / remove bumps it, so the
# member's open session ends on its next request and they sign in again
# under their new access. (Agent portal sessions are checked in
# Ajan::ApplicationController, since they don't go through Warden.)
# Sessions from before this shipped carry no version and count as 0.
Warden::Manager.after_set_user except: :fetch, scope: :partner_admin do |user, warden, _opts|
  next unless user.respond_to?(:staff_session_version)

  warden.session(:partner_admin)["staff_session_version"] = user.staff_session_version
end

Warden::Manager.after_set_user only: :fetch, scope: :partner_admin do |user, warden, _opts|
  next unless user.respond_to?(:staff_session_version)

  stored = warden.session(:partner_admin)["staff_session_version"] || 0
  next if stored == user.staff_session_version

  warden.logout(:partner_admin)
  throw :warden, scope: :partner_admin, message: :session_revoked
end

# Team page "Signed out · 1h ago": an explicit Partner Portal sign-out (also
# runs when Devise ends an idle session)
Warden::Manager.before_logout scope: :partner_admin do |user, _warden, _opts|
  user.record_portal_sign_out! if user.respond_to?(:record_portal_sign_out!)
end
