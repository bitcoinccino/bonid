# frozen_string_literal: true

require "rails_helper"

# Only healthcare, emergency and police partners see blood type / organ donor.
RSpec.describe Partner, "#may_see_medical_info?" do
  def partner(sector, dept = nil)
    build_stubbed(:partner, sector: sector, department_sector: dept)
  end

  it "allows hospitals, clinics, labs, emergency responders and police" do
    [ %w[healthcare hospital], %w[healthcare clinic], %w[healthcare lab], %w[ngo red_cross],
      %w[ngo disaster_relief], %w[law_enforcement pnh], [ "law_enforcement", nil ] ].each do |sector, dept|
      expect(partner(sector, dept).may_see_medical_info?).to be(true), "#{sector}/#{dept}"
    end
  end

  it "refuses everyone else, including pharmacies and insurers" do
    [ %w[finance commercial_bank], %w[government dgi], %w[government cep], %w[diplomacy embassy],
      %w[healthcare pharmacy], %w[healthcare medical_insurance], %w[insurance health_insurance],
      [ "healthcare", nil ] ].each do |sector, dept|
      expect(partner(sector, dept).may_see_medical_info?).to be(false), "#{sector}/#{dept}"
    end
  end
end
