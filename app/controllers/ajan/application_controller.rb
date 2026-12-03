# frozen_string_literal: true

# Ajan::ApplicationController
# ============================
# Base controller for the Agent Portal ("Pòtay Ajan").
#
# Serves any partner sector that has an agent-tier role — CEP Ajan Enskripsyon,
# ONACA Apantè/Notè, bank agents/tellers, etc. Sidebar + dashboard dispatch by
# sector (@current_partner.department_sector || .sector), same pattern as
# partner_portal/default.html.erb.
#
# Gates (in order):
#   1. authenticate_user!   — Devise; any User session works
#   2. ensure_agent_role    — must hold a partner_agent* / bank_agent / bank_teller rolify role
#   3. ensure_partner       — must be bound to a partner (set at invite time)
#   4. ensure_bonid_verified — field work requires a verified identity
module Ajan
  class ApplicationController < ApplicationController
    layout "ajan"

    before_action :require_ajan_user!
    before_action :ensure_active_agent
    before_action :ensure_current_staff_session
    before_action -> { current_agent&.touch_last_seen! } # Team page: Active now / last activity
    before_action :ensure_agent_role
    before_action :ensure_partner
    before_action :ensure_bonid_verified
    before_action :ensure_oath_accepted!
    before_action :remember_language

    # `current_agent` resolves from session[:ajan_user_id] (set at OTP verify).
    # Warden's :agent scope is also populated via sign_in(:agent, user), but
    # its per-scope session key has proven flaky across redirects on tunnelled
    # domains — the plain session key is the authoritative source here.
    helper_method :current_agent, :current_partner, :current_sector, :current_agent_role_key

    def current_agent
      @current_agent ||= resolve_current_agent
    end

    private

    def resolve_current_agent
      id = session[:ajan_user_id]
      return nil unless id.is_a?(Integer)

      User.find_by(id: id)
    end

    def require_ajan_user!
      return if current_agent

      redirect_to ajan_otp_sign_in_path,
                  alert: t("ajan.portal.need_sign_in")
    end

    # The Team page reset this member's sessions (role changed, suspended or
    # removed): sign in again. Sessions from before this shipped count as 0.
    def ensure_current_staff_session
      return if (session[:ajan_session_version] || 0) == current_agent.staff_session_version.to_i

      sign_out(:agent) if agent_signed_in?
      session.delete(:ajan_user_id)
      session.delete(:ajan_session_version)
      redirect_to ajan_otp_sign_in_path, alert: t("ajan.portal.need_sign_in")
    end

    # Suspended from the team (Team → Suspend sets active: false): end the
    # session, including one that was open when the suspension happened.
    def ensure_active_agent
      return if current_agent.active?

      sign_out(:agent) if agent_signed_in?
      session.delete(:ajan_user_id)
      redirect_to ajan_otp_sign_in_path, alert: t("alerts.access.account_suspended")
    end

    def ensure_agent_role
      return if current_agent_role_key.present?

      sign_out(:agent) if agent_signed_in?
      session.delete(:ajan_user_id)
      redirect_to ajan_otp_sign_in_path,
                  alert: t("ajan.portal.no_access")
    end

    def ensure_partner
      return if current_agent&.partner_id.present?

      sign_out(:agent) if agent_signed_in?
      session.delete(:ajan_user_id)
      redirect_to ajan_otp_sign_in_path,
                  alert: t("ajan.portal.no_team")
    end

    def ensure_bonid_verified
      return if current_agent&.bonid_verified?

      redirect_to ajan_otp_sign_in_path,
                  alert: t("ajan.portal.bonid_unverified")
    end

    # Gate every authenticated agent surface behind Ajan::OathController.
    # OathController skips this before_action to break the redirect loop.
    #
    # Acceptance is tracked in the SESSION (not on the User), so every fresh
    # login forces the agent to re-read and re-sign the oath — this is
    # intentional: field agents handle citizen identity in person and the
    # daily re-affirmation is part of the integrity posture. Bumping
    # Ajan::OathController::CURRENT_VERSION also invalidates stale sessions.
    # The User columns (ajan_oath_accepted_at/_version) remain as an audit
    # trail of the most recent acceptance.
    def ensure_oath_accepted!
      return unless current_agent
      return if session[:ajan_oath_accepted_version] == Ajan::OathController::CURRENT_VERSION

      redirect_to ajan_oath_path
    end

    # Navbar language switch (remember_lang=1): save the pick as the agent's
    # preferred_locale, then drop the flag from the URL. Same as the partner
    # portal (PartnerPortal::BaseController#remember_language).
    def remember_language
      return unless params[:remember_lang].present?

      locale = I18n.locale.to_s
      if current_agent && User::CITIZEN_LOCALES.include?(locale) && current_agent.preferred_locale != locale
        current_agent.update_column(:preferred_locale, locale)
      end
      # Only clean the address on page loads (GET or HEAD), never on a form post
      redirect_to url_for(request.query_parameters.except("remember_lang")) if request.get? || request.head?
    end

    def current_partner
      @current_partner ||= current_agent&.partner
    end

    # Sector drives sidebar partial selection + dashboard widgets.
    # Falls back to "default" when a partner has no sector set.
    def current_sector
      @current_sector ||= (current_partner&.department_sector || current_partner&.sector).to_s.downcase.presence || "default"
    end

    # The specific agent-tier role this user holds on this partner.
    # Returns the first match — users are expected to hold one agent role
    # per partner (enforced at invite time).
    def current_agent_role_key
      return nil unless current_agent

      @current_agent_role_key ||=
        (current_agent.roles.pluck(:name) & GovernmentRoleConstants.agent_role_keys).first
    end
  end
end
