# frozen_string_literal: true

require "rails_helper"

# Public pricing shows only the three tiers on sale in v1, in dollars.
RSpec.describe "Public pricing page", type: :request do
  it "lists Standard, Verification and Premium only, with real per-call prices" do
    get pricing_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Standard", "Verification", "Premium", "$0.10", "$0.45", "$0.85", "1 credit = $1.00 USD", "25 free dashboard lookups")
    expect(response.body).not_to include("$0.49", "$1.49", "$1.99", "$0.99", "$1.29", "1 Credit = $0.01", "credits ($")
  end
end
