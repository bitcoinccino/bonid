# frozen_string_literal: true

require "rails_helper"

# A citizen in the US can save their address (it used to fail on the
# required Haitian communal section).
RSpec.describe "Profile address in the United States", type: :request do
  let!(:citizen) { create(:user, :profile_complete, preferred_locale: "en") }

  before { sign_in citizen, scope: :citizen }

  it "saves street, apt, city, state and ZIP" do
    patch citizens_profile_path, params: {
      user: { address_attributes: { id: citizen.address&.id, country: "United States", street_address: "1234 Miramar Pkwy",
                                    street_address_2: "Apt 2B", city: "Miramar", state: "FL", postal_code: "33025-1234" }.compact }
    }

    address = citizen.reload.address
    expect(address).to have_attributes(country: "United States", city: "Miramar", state: "FL",
                                       postal_code: "33025-1234", communal_section_id: nil)
  end

  it "shows the US fields on the profile form" do
    get edit_citizens_profile_path

    expect(response.body).to include("abroad_address_fields", "State / Territory", "Puerto Rico", "District of Columbia", "ZIP code")
  end
end
