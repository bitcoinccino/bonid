# frozen_string_literal: true

require "rails_helper"

RSpec.describe CinNumberValidator do
  describe ".valid? (the document's own number)" do
    it "accepts the 9-character CIN card number" do
      expect(described_class.valid?("T1K2N8697", :cin)).to be(true)
      expect(described_class.valid?("t1k2n8697", :cin)).to be(true)
    end

    it "rejects a NINU typed where the card number goes" do
      expect(described_class.valid?("0123456789", :cin)).to be(false)
    end

    it "accepts a passport number and rejects a NINU there too" do
      expect(described_class.valid?("R10772334", :passport)).to be(true)
      expect(described_class.valid?("0123456789", :passport)).to be(false)
    end
  end

  describe ".valid_ninu?" do
    it "accepts 10 digits, with or without separators" do
      expect(described_class.valid_ninu?("0123456789")).to be(true)
      expect(described_class.valid_ninu?("012-345-6789")).to be(true)
    end

    it "rejects anything else" do
      expect(described_class.valid_ninu?("T1K2N8697")).to be(false)
      expect(described_class.valid_ninu?("012345678")).to be(false)
      expect(described_class.valid_ninu?("")).to be(false)
      expect(described_class.valid_ninu?(nil)).to be(false)
    end
  end

  describe "User#legacy_cin? (the update banner)" do
    let(:user) { create(:user, :with_address) }

    it "is false with both numbers right" do
      user.assign_attributes(id_type: :cin, id_number: "T1K2N8697", ninu: "0123456789")
      expect(user.legacy_cin?).to be(false)
    end

    it "is true when the NINU is missing" do
      user.assign_attributes(id_type: :cin, id_number: "T1K2N8697", ninu: nil)
      expect(user.legacy_cin?).to be(true)
    end

    it "is true when the NINU sits where the card number goes" do
      user.assign_attributes(id_type: :cin, id_number: "0123456789", ninu: "0123456789")
      expect(user.legacy_cin?).to be(true)
    end
  end
end
