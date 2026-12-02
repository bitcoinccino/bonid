# frozen_string_literal: true

require "rails_helper"

# One sidebar for every partner: the same translated core links, plus
# live sector tools only where a sector has them.
RSpec.describe "partner_portal/shared/sidebars/_sidebar_core", type: :view do
  def render_for(sector:, department_sector: nil, locale: :en)
    partner = build_stubbed(:partner, sector: sector, department_sector: department_sector, credit_balance: 0)
    assign(:current_partner, partner)
    I18n.with_locale(locale) { render partial: "partner_portal/shared/sidebars/sidebar_core" }
    CGI.unescapeHTML(rendered)
  end

  CORE = [ "Dashboard", "Verifications", "Team", "Analytics", "API", "Settings", "Billing" ].freeze

  around do |ex|
    original = ENV["CITIZEN_SERVICES_ENABLED"]
    ex.run
  ensure
    original.nil? ? ENV.delete("CITIZEN_SERVICES_ENABLED") : ENV["CITIZEN_SERVICES_ENABLED"] = original
  end

  it "has no Services link while Services is paused for v1" do
    ENV.delete("CITIZEN_SERVICES_ENABLED")
    expect(render_for(sector: "finance", department_sector: "commercial_bank")).not_to include(">Services<")
  end

  it "shows the Services link when Services is turned on" do
    ENV["CITIZEN_SERVICES_ENABLED"] = "true"
    expect(render_for(sector: "finance", department_sector: "commercial_bank")).to include(">Services<")
  end

  it "gives a bank the core links and no placeholder items" do
    html = render_for(sector: "finance", department_sector: "commercial_bank")
    CORE.each { |label| expect(html).to include(">#{label}<") }
    # Scanning a BonID lives on the dashboard, so no separate link
    expect(html).not_to include("/partner_portal/scans")
    expect(html).not_to include("Byento", "Sector tools", 'href="#"')
  end

  it "gives an embassy, ONI, immigration and healthcare the same core" do
    [ %w[diplomacy embassy], %w[government oni], %w[government immigration], %w[healthcare hospital] ].each do |sector, dept|
      html = render_for(sector: sector, department_sector: dept)
      expect(html).to include(partner_portal_verifications_path, partner_portal_credits_path)
      expect(html).to include(">Billing<") # credits + billing: one item, linking to /credits
      expect(html).not_to include('href="/partner_portal/billing"')
    end
  end

  it "adds DGI's live tools under Sector tools" do
    html = render_for(sector: "government", department_sector: "dgi")
    expect(html).to include("Sector tools", partner_portal_dgi_review_index_path, partner_portal_dgi_cash_payments_path)
  end

  it "adds CEP's electoral tools" do
    html = render_for(sector: "government", department_sector: "cep")
    expect(html).to include(partner_portal_voter_registry_path, partner_portal_electoral_offices_path, partner_portal_polling_centers_path)
  end

  it "gives PNH its own dashboard and API pages plus officer tools" do
    html = render_for(sector: "law_enforcement", department_sector: "pnh")
    expect(html).to include(partner_portal_law_enforcement_dashboard_path, partner_portal_law_enforcement_api_keys_path,
                            partner_portal_law_enforcement_officers_path, partner_portal_law_enforcement_incident_reports_path)
    expect(html).not_to include('href="#"')
  end

  it "routes mairies and ministries to the government tools" do
    html = render_for(sector: "government", department_sector: "mairie")
    expect(html).to include(partner_portal_schemas_path)
  end

  it "is translated" do
    expect(render_for(sector: "finance", department_sector: "commercial_bank", locale: :ht)).to include(">Ekip<", ">Paramèt<", ">Dekonekte<")
    expect(render_for(sector: "finance", department_sector: "commercial_bank", locale: :fr)).to include(">Équipe<", ">Paramètres<", ">Facturation<")
  end
end
