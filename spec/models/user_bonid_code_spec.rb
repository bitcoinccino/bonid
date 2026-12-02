# frozen_string_literal: true

require "rails_helper"

# A code stored before a name change (marriage, typo fix) must still find
# the citizen — partner records and contacts never turn into "not found".
RSpec.describe User, ".find_by_bonid_code" do
  let!(:citizen) { create(:user, :profile_complete, :verified) }

  it "finds the citizen by the current code, any case or spacing" do
    expect(User.find_by_bonid_code("  #{citizen.bonid.downcase} ")).to eq(citizen)
  end

  it "follows a name-change alias from the old code to the citizen" do
    old_code = "OLD-1990-F-OU-P0001-AAA"
    BonidAlias.create!(user: citizen, old_bonid: old_code, new_bonid: citizen.bonid)

    expect(User.find_by_bonid_code(old_code)).to eq(citizen)
  end

  it "follows a chain of changes (A → B → current)" do
    BonidAlias.create!(user: citizen, old_bonid: "AA-1", new_bonid: "BB-1")
    BonidAlias.create!(user: citizen, old_bonid: "BB-1", new_bonid: citizen.bonid)

    expect(User.find_by_bonid_code("AA-1")).to eq(citizen)
  end

  it "returns nil for blank or unknown codes" do
    expect(User.find_by_bonid_code("")).to be_nil
    expect(User.find_by_bonid_code("ZZ-0000-X-XX-P0000-000")).to be_nil
  end
end
