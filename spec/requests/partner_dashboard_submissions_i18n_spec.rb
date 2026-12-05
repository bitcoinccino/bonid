# frozen_string_literal: true

require "rails_helper"

# The dashboard's submissions section (shown only when citizen services are
# on) follows the portal language instead of always showing Kreyòl.
RSpec.describe "Partner dashboard submissions section languages", type: :request do
  around do |ex|
    original = ENV["CITIZEN_SERVICES_ENABLED"]
    ENV["CITIZEN_SERVICES_ENABLED"] = "true"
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

  before do
    allow(Redis).to receive(:new).and_return(instance_double(Redis, get: nil, incr: 1, expire: true, del: 1))
    create(:partner_schema, partner: partner, name: "Account opening", record_type: "service", sector: "finance", visibility: "public", structure: { "fields" => [] },
                            citizen_facing: true, active: true, schema_status: "published",
                            service_category: "application")
    sign_in admin, scope: :partner_admin
  end

  {
    # With a published service and no submissions yet: quick actions show,
    # the list itself only appears once there are submissions.
    "en" => [ "Quick actions", "Manage" ],
    "fr" => [ "Actions rapides", "Gérer" ],
    "ht" => [ "Aksyon rapid", "Jere" ]
  }.each do |lang, texts|
    it "renders in #{lang}" do
      get partner_portal_dashboard_path(lang: lang)

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(*texts)
      expect(response.body).not_to include("Aksyon Rapid", "Lis Soumisyon") # old hard-coded Kreyòl
    end
  end
end
