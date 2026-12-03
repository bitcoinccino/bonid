# frozen_string_literal: true

require "rails_helper"

# v1 launches as pure identity verification: partner Services is paused by
# the same switch as the citizen side (CITIZEN_SERVICES_ENABLED).
RSpec.describe "Partner Services (paused for v1)", type: :request do
  around do |ex|
    original = ENV["CITIZEN_SERVICES_ENABLED"]
    ex.run
  ensure
    original.nil? ? ENV.delete("CITIZEN_SERVICES_ENABLED") : ENV["CITIZEN_SERVICES_ENABLED"] = original
  end

  let(:partner) do
    create(:partner, sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current,
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end
  let(:stream) { { "Accept" => "text/vnd.turbo-stream.html" } }

  before do
    allow(Redis).to receive(:new).and_return(instance_double(Redis, get: nil, incr: 1, expire: true, del: 1))
    sign_in admin, scope: :partner_admin
  end

  def verified_card_html
    citizen = create(:identity_submission, :approved).tap { |s| s.update_columns(bonid: "DL-1988-M-OU-P8697XDS") }
    post partner_portal_bonid_lookups_path, params: { bonid_lookup: { bonid: "697XDS" } }, headers: stream
    post confirm_partner_portal_bonid_lookup_path(citizen.id), params: { confirmed: "true" }, headers: stream
    response.body
  end

  context "while paused (default)" do
    before { ENV.delete("CITIZEN_SERVICES_ENABLED") }

    it "keeps Services and Submissions out of the portal" do
      get partner_portal_services_path
      expect(response).to redirect_to(partner_portal_dashboard_path)
      get partner_portal_submissions_path
      expect(response).to redirect_to(partner_portal_dashboard_path)
    end

    it "shows a verification-only dashboard" do
      get partner_portal_dashboard_path

      expect(response.body).not_to include(partner_portal_services_path, "Active services", "Citizens served", "awaiting review")
      expect(response.body).to include("Scans this month", "Mismatches today")
    end

    it "shows no services on the verified scan card" do
      html = verified_card_html

      expect(html).not_to include(%(class="no-services-title"), %(class="btn-render-service"), new_partner_portal_service_path)
    end
  end

  context "when turned on" do
    before { ENV["CITIZEN_SERVICES_ENABLED"] = "true" }

    it "brings back the pages, sidebar link and dashboard counters" do
      get partner_portal_services_path
      expect(response).to have_http_status(:ok)

      get partner_portal_dashboard_path
      expect(response.body).to include(partner_portal_services_path, "Active services")
    end

    it "brings back the services box on the verified scan card" do
      expect(verified_card_html).to include(%(class="no-services-title"), "Create a service")
    end
  end
end
