# frozen_string_literal: true

# One sidebar for every partner: the core BonID links, then a short
# "sector tools" group only for sectors that have live v1 pages.
# Labels come from partner_portal.sidebar.* (en / fr / ht).
module PartnerSidebarHelper
  GOVERNMENT_SECTORS = %w[archives_nationales mairie municipality ministry customs].freeze
  EMBASSY_SECTORS    = %w[embassy consulate international_org un_agency].freeze
  POLICE_SECTORS     = %w[pnh law_enforcement].freeze

  # Which sector-tools group a partner gets (nil = core only)
  def partner_sidebar_group(partner)
    key = (partner&.department_sector.presence || partner&.sector).to_s.downcase
    return :police     if key.in?(POLICE_SECTORS) || partner&.sector.to_s == "law_enforcement"
    return :embassy    if key.in?(EMBASSY_SECTORS)
    return :government if key.in?(GOVERNMENT_SECTORS)

    key.to_sym if key.in?(%w[dgi cep onaca])
  end

  def partner_sidebar_core_items(partner)
    police = partner_sidebar_group(partner) == :police
    [
      { key: :dashboard,     icon: "ri-dashboard-line",
        path: police ? partner_portal_law_enforcement_dashboard_path : partner_portal_dashboard_path,
        active: request.path.end_with?("/dashboard") || current_page?(partner_portal_dashboard_path) },
      { key: :services,      icon: "ri-service-line",          path: partner_portal_services_path,      match: "/services" },
      { key: :scan,          icon: "ri-qr-scan-2-line",        path: partner_portal_scans_path,         match: "/scans" },
      { key: :verifications, icon: "ri-user-search-line",      path: partner_portal_verifications_path, match: "/verifications" },
      { key: :team,          icon: "ri-team-line",             path: partner_portal_team_index_path,    match: "/team" },
      { key: :analytics,     icon: "ri-bar-chart-box-line",    path: partner_portal_analytics_path,     match: "/analytics" },
      { key: :api,           icon: "ri-code-s-slash-line",
        path: police ? partner_portal_law_enforcement_api_keys_path : partner_portal_api_keys_path, match: "/api_keys" },
      { key: :settings,      icon: "ri-settings-3-line",       path: partner_portal_settings_path,      match: "/settings" }
    ]
  end

  def partner_sidebar_money_items(partner)
    balance = partner&.credit_balance.to_d
    [
      { key: :credits, icon: "ri-coin-line", path: partner_portal_credits_path, match: "/credits",
        badge: (balance.positive? ? "$#{number_with_precision(balance, precision: 2)}" : nil) },
      { key: :billing, icon: "ri-money-dollar-circle-line", path: partner_portal_billing_path, match: "/billing" }
    ]
  end

  # Only pages that exist and work today. Placeholders ("Byento") and
  # filtered copies of core pages are left out.
  def partner_sidebar_sector_items(partner)
    case partner_sidebar_group(partner)
    when :police
      [
        { key: :incident_reports, icon: "ri-file-list-3-line", path: partner_portal_law_enforcement_incident_reports_path, match: "/incident_reports" },
        { key: :officers, icon: "ri-police-badge-line", path: partner_portal_law_enforcement_officers_path,
          active: request.path.include?("/officers") && !request.path.include?("invitation") },
        { key: :invite_officer, icon: "ri-user-add-line", path: new_partner_portal_law_enforcement_officer_invitation_path,
          active: request.path.include?("invitation") && !request.path.include?("bulk") },
        { key: :invite_officers_bulk, icon: "ri-group-line", path: bulk_new_partner_portal_law_enforcement_officer_invitations_path, match: "bulk" }
      ]
    when :dgi
      [
        { key: :dgi_review, icon: "ri-file-search-line", path: partner_portal_dgi_review_index_path, match: "/dgi_review" },
        { key: :dgi_payments, icon: "ri-bank-card-line", path: partner_portal_dgi_cash_payments_path, match: "/dgi_cash_payments" },
        { key: :audit_logs, icon: "ri-shield-keyhole-line", path: partner_portal_partner_audit_logs_path, match: "/partner_audit_logs" }
      ]
    when :cep
      [
        { key: :voter_registry, icon: "ri-file-list-3-line", path: partner_portal_voter_registry_path, match: "/voter_registry" },
        { key: :electoral_offices, icon: "ri-building-4-line", path: partner_portal_electoral_offices_path, match: "/electoral_offices" },
        { key: :diplomatic_missions, icon: "ri-global-line", path: partner_portal_diplomatic_missions_path, match: "/diplomatic_missions" },
        { key: :polling_centers, icon: "ri-map-pin-line", path: partner_portal_polling_centers_path, match: "/polling_centers" }
      ]
    when :embassy
      [
        { key: :polling_centers, icon: "ri-map-pin-line", path: partner_portal_polling_centers_path, match: "/polling_centers" },
        { key: :audit_logs, icon: "ri-shield-keyhole-line", path: partner_portal_partner_audit_logs_path, match: "/partner_audit_logs" }
      ]
    when :government, :onaca
      [
        { key: :schemas, icon: "ri-file-settings-line", path: partner_portal_schemas_path, match: "/schemas" }
      ]
    else
      []
    end
  end

  def partner_sidebar_active?(item)
    return item[:active] if item.key?(:active)

    item[:match].present? && request.path.include?(item[:match])
  end
end
