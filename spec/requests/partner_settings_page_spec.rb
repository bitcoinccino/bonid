# frozen_string_literal: true

require "rails_helper"

# Settings: one page, four sections. The signing-secret button sits in the
# Webhooks section but submits its own form (forms can't nest).
RSpec.describe "Partner settings page", type: :request do
  let(:partner) do
    create(:partner, sector: "finance", department_sector: "commercial_bank", verified_at: Time.current,
                     guidelines_accepted_at: Time.current,
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, guidelines_confirmed_at: Time.current).tap { |u| u.add_role(:partner_admin) }
  end

  before { sign_in admin, scope: :partner_admin }

  it "renders billing and webhooks, links to team / API keys / organization, and one save button" do
    get partner_portal_settings_path(lang: "en")

    expect(response).to have_http_status(:ok)
    %w[id="billing-details" id="webhooks" href="#webhooks"].each { |s| expect(response.body).to include(s) }
    expect(response.body).to include(partner_portal_team_index_path, partner_portal_api_keys_path, edit_partner_portal_partner_admin_profile_path)
    expect(response.body).not_to include('id="contact"', 'name="partner[contact_person]"')
    expect(response.body.scan('value="Save changes"').size).to eq(1)
    expect(response.body).to include('label class="st-label" for="partner_nif"')
  end

  it "puts the secret button in the Webhooks section, wired to its own form" do
    get partner_portal_settings_path(lang: "en")

    webhooks = response.body[/id="webhooks".*?<\/section>/m]
    expect(webhooks).to include('form="webhookSecretForm"', "Create secret")
    expect(response.body).to include('id="webhookSecretForm"')

    expect { post regenerate_webhook_secret_partner_portal_settings_path }
      .to change { partner.reload.webhook_secret.present? }.from(false).to(true)
  end

  it "asks before rotating an existing secret" do
    partner.generate_webhook_secret!
    get partner_portal_settings_path(lang: "en")

    expect(response.body).to include("Create new secret", "data-turbo-confirm=")
  end

  it "saves billing fields; contact details belong to the Organization page" do
    patch partner_portal_setting_path(partner), params: { partner: { contact_person: "Marie", billing_legal_name: "Banque SA" } }

    expect(response).to redirect_to(partner_portal_settings_path)
    expect(partner.reload.billing_legal_name).to eq("Banque SA")
    expect(partner.contact_person).not_to eq("Marie")
  end
end
