# frozen_string_literal: true

require "rails_helper"

# Partner portal and public pages write a masked BonID the same way the
# citizen dashboard does (citizen_masked_bonid), never with a made-up "MB".
RSpec.describe "BonID masking", type: :helper do
  describe "#mask_bonid (partner portal)" do
    it "matches the citizen dashboard: real initials + last 6" do
      expect(helper.mask_bonid("DL-1988-M-OU-P8697XDS")).to eq("DL-****-*-**-697XDS")
      expect(helper.mask_bonid("DL-1988-M-OU-P8697XDS")).to eq(helper.citizen_masked_bonid("DL-1988-M-OU-P8697XDS"))
    end

    it "handles a dash before the checksum" do
      expect(helper.mask_bonid("MB-1968-M-OU-P8697-XDS")).to eq("MB-****-*-**-697XDS")
    end

    it "never invents initials" do
      expect(helper.mask_bonid("JP-1975-F-ND-P3697XDS")).to start_with("JP-")
    end

    it "returns a dash for a blank BonID" do
      expect(helper.mask_bonid(nil)).to eq("—")
    end
  end

  describe "#mask_bonid_public" do
    it "uses the same shape with only the last 4" do
      expect(helper.mask_bonid_public("DL-1988-M-OU-P8697XDS")).to eq("DL-****-*-**-**7XDS")
    end
  end
end
