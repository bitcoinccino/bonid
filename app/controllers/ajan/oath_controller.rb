# frozen_string_literal: true

# Ajan::OathController
# ====================
# Gates the Agent Portal behind a signed oath. Every ajan must read and
# acknowledge the oath (one confirmation box + submit) before the Tablo
# becomes accessible. The acceptance is stamped on User with a version
# string; bumping CURRENT_VERSION forces every agent to re-accept on
# their next login.
#
# Mirrors partner_portal/guidelines_acceptance_controller.rb but scoped
# per-agent (not per-partner), since every individual agent is expected
# to read and sign.
module Ajan
  class OathController < Ajan::ApplicationController
    skip_before_action :ensure_oath_accepted!

    # Use a minimal full-screen layout so the ajan reads the oath before any
    # partner chrome (sidebar / navbar) appears. Same pattern as partner_portal
    # guidelines_acceptance_controller → "partner_portal/public".
    layout "partner_portal/public"

    CURRENT_VERSION = "v1"

    # Oath sections: key => [icon, colour, one icon per item]. The words are in
    # config/locales/ajan_oath.{ht,fr,en}.yml (ajan.oath.sections.<key>).
    OATH_SECTIONS = {
      "entegrite" => [ "ri-shield-check-line", "#1D4ED8", %w[ri-checkbox-circle-line ri-money-dollar-circle-line ri-user-follow-line] ],
      "done_prive" => [ "ri-file-lock-line", "#059669", %w[ri-eye-off-line ri-database-2-line ri-lock-2-line] ],
      "respe" => [ "ri-hand-heart-line", "#7C3AED", %w[ri-equalizer-line ri-customer-service-2-line ri-accessibility-line] ],
      "rapo" => [ "ri-alarm-warning-line", "#B91C1C", %w[ri-spy-line ri-error-warning-line ri-message-3-line] ],
      "lwa" => [ "ri-scales-3-line", "#B45309", %w[ri-file-search-line ri-building-4-line ri-scales-2-line ri-quill-pen-line] ],
    }.freeze

    # GET /ajan/serman
    def index
      # If the agent already signed the oath in THIS session, send them
      # straight to Tablo. (Acceptance is session-scoped — every new login
      # re-prompts.)
      if session[:ajan_oath_accepted_version] == CURRENT_VERSION
        redirect_to ajan_tablo_path, notice: t("ajan.portal.oath_already")
        return
      end

      @agent            = current_agent
      @partner          = current_partner
      @version          = CURRENT_VERSION
      @oath_items       = oath_items
      @bonid_submission = current_agent&.verified_identity_submission
    end

    # POST /ajan/serman
    def accept
      unless params[:confirmed] == "1"
        redirect_to ajan_oath_path,
                    alert: t("ajan.portal.oath_check_box")
        return
      end

      # Gate for THIS session only — next login clears the session and the
      # agent must re-sign. Persist the columns too so admins have an audit
      # trail of the most recent acceptance timestamp + version.
      session[:ajan_oath_accepted_version] = CURRENT_VERSION

      current_agent.update!(
        ajan_oath_accepted_at: Time.current,
        ajan_oath_version:     CURRENT_VERSION
      )

      # Audit on the agent's partner so admins can see who accepted and when.
      if current_partner.present?
        PartnerAuditLog.log!(
          current_partner,
          current_agent,
          "ajan_oath_accepted",
          {
            version:    CURRENT_VERSION,
            agent_id:   current_agent.id,
            agent_name: current_agent.full_name,
            ip_address: request.remote_ip,
            user_agent: request.user_agent
          }
        )
      end

      redirect_to ajan_tablo_path,
                  notice: t("ajan.portal.oath_signed")
    end

    private

    # Shared accordion format — mirrors citizens/election/vote/oath.html.erb:
    # each card has a summary, an icon/color, and a list of bullet points
    # (items) surfaced with check-icons in the body.
    def oath_items
      OATH_SECTIONS.map do |key, (icon, color, item_icons)|
        text = t("ajan.oath.sections.#{key}")
        { key: key, title: text[:title], summary: text[:summary], icon: icon, color: color,
          items: item_icons.zip(text[:items_html]).map { |i, html| { icon: i, text: html } } }
      end
    end
  end
end
