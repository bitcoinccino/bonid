# frozen_string_literal: true

require "rails_helper"

# Devices (Paramètres → Sécurité) and sign-in history (Activité → Connexions)
# point to each other.
RSpec.describe "Devices ↔ sign-in history links", type: :request do
  let(:citizen) { create(:user, :profile_complete, preferred_locale: "fr") }

  before { sign_in citizen, scope: :citizen }

  it "links the devices panel to the Connexions tab" do
    get citizens_settings_path
    link = response.body[/<a[^>]*class="settings-cross-link[^"]*"[^>]*>/]
    expect(link).to include("/citizens/activity?").and include("tab=sessions")
    expect(response.body).to include(I18n.t("citizen_portal.settings.devices.see_history", locale: :fr))
  end

  it "links the Connexions tab to the devices panel" do
    get citizens_activity_path(tab: "sessions")
    expect(response.body).to include("#settings-devices-panel")
    expect(response.body).to include(I18n.t("citizen_portal.activity.manage_devices", locale: :fr))
  end

  it "doesn't show the devices link on other tabs" do
    get citizens_activity_path(tab: "all")
    expect(response.body).not_to include(%(class="activity-cross-link"))
  end
end
