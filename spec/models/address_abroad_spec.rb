# frozen_string_literal: true

require "rails_helper"

# Citizens living abroad: no Haitian communal section; US addresses carry a
# city, a state (50 + DC + PR) and a ZIP code.
RSpec.describe Address, "abroad" do
  let(:user) { create(:user) }

  def us(**attrs)
    Address.new({ addressable: user, country: "United States", street_address: "1234 Miramar Pkwy",
                  street_address_2: "Apt 2B", city: "Miramar", state: "FL", postal_code: "33025" }.merge(attrs))
  end

  it "saves a US address without any Haitian fields and prints it on one line" do
    address = us(state: " fl ")
    address.save!

    expect(address.reload).to have_attributes(communal_section_id: nil, department_id: nil, state: "FL")
    expect(address.formatted_address).to eq("1234 Miramar Pkwy, Apt 2B, Miramar, FL 33025, United States")
    expect(user.reload.formatted_address).to eq("1234 Miramar Pkwy, Apt 2B, Miramar, FL 33025, United States")
  end

  it "accepts DC, Puerto Rico and ZIP+4" do
    expect(us(state: "DC", postal_code: "20001-1234")).to be_valid
    expect(us(state: "PR", city: "San Juan", postal_code: "00901")).to be_valid
  end

  it "refuses a missing city, an unknown state or a bad ZIP" do
    address = us(city: "", state: "ZZ", postal_code: "3302")

    expect(address).not_to be_valid
    expect(address.errors.attribute_names).to include(:city, :state, :postal_code)
  end

  it "drops Haitian fields posted by the hidden Haiti dropdowns" do
    section = CommunalSection.first || skip("no communal sections loaded")
    address = us(communal_section_id: section.id, department_id: section.commune.arrondissement.department_id)
    address.save!

    expect(address.reload.attributes.values_at("communal_section_id", "department_id")).to eq([ nil, nil ])
  end

  it "needs only street and city in other countries" do
    expect(Address.new(addressable: user, country: "Canada", street_address: "1 Rue X", city: "Montréal")).to be_valid
  end

  it "clears city and state on a Haitian address" do
    address = build(:address, addressable: user, city: "Miramar", state: "FL")
    address.valid?

    expect([ address.city, address.state ]).to eq([ nil, nil ])
  end
end
