# frozen_string_literal: true

require "rails_helper"

RSpec.describe CinNumberValidator do
  describe ".valid? for CIN" do
    it "accepts the 10-digit NINU from the CIN card, with or without separators" do
      expect(described_class.valid?("0123456789", :cin)).to be(true)
      expect(described_class.valid?("012-345-6789", :cin)).to be(true)
    end

    it "rejects the card's own 9-character number: the NINU is required" do
      expect(described_class.valid?("T1K2N8697", :cin)).to be(false)
    end

    it "rejects other lengths and characters" do
      expect(described_class.valid?("012345678", :cin)).to be(false)
      expect(described_class.valid?("12345678901234", :cin)).to be(false)
      expect(described_class.valid?("", :cin)).to be(false)
    end
  end

  describe ".generation" do
    it "still recognises a legacy card number so the profile can be flagged" do
      expect(described_class.generation("0123456789")).to eq(:ninu)
      expect(described_class.generation("T1K2N8697")).to eq(:cin_card)
      expect(described_class.generation("bad")).to be_nil
    end
  end

  it "makes a profile holding a card number a legacy CIN" do
    user = create(:user, :with_address)
    user.assign_attributes(id_type: :cin, id_number: "T1K2N8697")
    expect(user).not_to be_valid
    expect(user.legacy_cin?).to be(true)
  end

  it "lets a citizen save their NINU as their CIN" do
    user = create(:user, :with_address)
    user.assign_attributes(id_type: :cin, id_number: "0123456789")
    expect(user).to be_valid
  end
end
