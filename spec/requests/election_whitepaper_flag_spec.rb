# frozen_string_literal: true

require "rails_helper"

# The BonVote white paper is a future feature: hidden until FEATURE_BONVOTE_TALLY.
RSpec.describe "BonVote white paper (future feature)", type: :request do
  around do |ex|
    old = ENV["FEATURE_BONVOTE_TALLY"]
    ex.run
  ensure
    ENV["FEATURE_BONVOTE_TALLY"] = old
  end

  it "is not found while the flag is off" do
    ENV["FEATURE_BONVOTE_TALLY"] = nil
    get election_whitepaper_path
    expect(response).to have_http_status(:not_found)
    get election_livreblanc_path
    expect(response).to have_http_status(:not_found)
  end

  it "has no nav links on the public receipt-verify page while off" do
    ENV["FEATURE_BONVOTE_TALLY"] = nil
    get election_audit_verify_path
    expect(response.body).not_to include(election_whitepaper_path, election_livreblanc_path)
  end

  it "comes back when the flag is on" do
    ENV["FEATURE_BONVOTE_TALLY"] = "true"
    get election_whitepaper_path
    expect(response).to have_http_status(:ok)
  end
end
