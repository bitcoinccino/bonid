# frozen_string_literal: true

require "rails_helper"

# The 6 characters a partner types (3 CIN digits + 3 checksum chars) aren't
# unique across citizens. When they match more than one BonID the service
# returns nobody and asks for more, instead of silently picking the newest.
RSpec.describe BonidLookupService, "short-code lookups" do
  def approved_with_bonid(bonid, verified_at: Time.current)
    create(:identity_submission, :approved).tap do |s|
      s.update_columns(bonid: bonid, verified_at: verified_at)
    end
  end

  def lookup(params)
    described_class.new(params, nil).perform
  end

  it "finds the citizen when only one BonID ends with the code" do
    mine = approved_with_bonid("DL-1988-M-OU-P8697XDS")

    result = lookup(bonid: "697XDS")

    expect(result.success?).to be(true)
    expect(result.status).to eq(:suffix_lookup_pending_confirmation)
    expect(result.submission).to eq(mine)
  end

  context "when two citizens' BonIDs end with the same 6 characters" do
    let!(:older) { approved_with_bonid("DL-1988-M-OU-P8697XDS", verified_at: 2.days.ago) }
    let!(:newer) { approved_with_bonid("JP-1975-F-ND-P3697XDS", verified_at: 1.hour.ago) }

    it "returns nobody and asks for the birth year" do
      result = lookup(bonid: "697XDS")

      expect(result.success?).to be(false)
      expect(result.status).to eq(:multiple_matches)
      expect(result.submission).to be_nil
      expect(result.user).to be_nil
      expect(result.error).to include("birth year")
    end

    it "finds the right person once the birth year is given" do
      result = lookup(bonid: "697XDS", birth_year: "1988")

      expect(result.success?).to be(true)
      expect(result.submission).to eq(older)
    end

    it "still returns nobody if the birth year matches both" do
      approved_with_bonid("MC-1988-F-SD-P5697XDS")

      result = lookup(bonid: "697XDS", birth_year: "1988")

      expect(result.status).to eq(:multiple_matches)
      expect(result.submission).to be_nil
      expect(result.error).to include("Scan the QR code")
    end

    it "ignores a birth year that isn't a year" do
      result = lookup(bonid: "697XDS", birth_year: "88")

      expect(result.status).to eq(:multiple_matches)
    end
  end
end
