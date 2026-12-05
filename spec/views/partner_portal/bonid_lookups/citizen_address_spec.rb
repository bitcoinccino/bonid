# frozen_string_literal: true

require "rails_helper"

# Scan results show the citizen's full Haitian address in international
# (UPU) postal order: street, communal section, "POSTAL COMMUNE, DEPARTMENT",
# then the country alone on the last line.
RSpec.describe "partner_portal/bonid_lookups/_citizen_address", type: :view do
  def addr(**overrides)
    double("Address", {
      street_address: "Rue Rebbeca #12", locality: nil,
      communal_section: double(name: "6e Section La Fosse"),
      postal_code: "ht6180", commune: double(name: "Tabarre"),
      department: double(name: "Ouest"), country: "Haiti"
    }.merge(overrides))
  end

  it "prints every part of the address on its own line" do
    render partial: "partner_portal/bonid_lookups/citizen_address", locals: { addr: addr }

    lines = Nokogiri::HTML(rendered).css(".address-lines > div").map { |d| d.text.strip }
    expect(lines).to eq([ "Rue Rebbeca #12", "6e Section La Fosse", "HT6180 TABARRE, OUEST", "HAITI" ])
  end

  it "skips parts that are missing and still names the country" do
    render partial: "partner_portal/bonid_lookups/citizen_address",
           locals: { addr: addr(communal_section: nil, postal_code: nil, department: nil, country: nil) }

    lines = Nokogiri::HTML(rendered).css(".address-lines > div").map { |d| d.text.strip }
    expect(lines).to eq([ "Rue Rebbeca #12", "TABARRE", "HAITI" ])
  end
end
