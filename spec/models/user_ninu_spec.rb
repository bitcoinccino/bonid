# frozen_string_literal: true

require "rails_helper"

# Profile wizard: CIN and passport both need the 10-digit NINU next to the
# document's own number. Other saves (no enforce flag) stay unaffected.
RSpec.describe User, "NINU on the profile wizard", type: :model do
  let(:user) { create(:user) }

  %w[cin passport].each do |type|
    context "with a #{type}" do
      before do
        user.assign_attributes(id_type: type, id_number: type == "cin" ? "T1K2N8697" : "R10772334")
        user.enforce_ninu = true
      end

      it "requires the NINU" do
        user.ninu = ""
        expect(user).not_to be_valid
        expect(user.errors[:ninu]).to include(I18n.t("alerts.validation.user.ninu_required"))
      end

      it "rejects a NINU that isn't 10 digits" do
        user.ninu = "12345"
        expect(user).not_to be_valid
        expect(user.errors[:ninu]).to include(I18n.t("alerts.validation.user.ninu_format"))
      end

      it "keeps both numbers, each in its own field" do
        user.ninu = "01234 56789"
        expect(user).to be_valid
        expect(user.ninu).to eq("0123456789")
        expect(user.id_number).not_to eq("0123456789")
      end
    end
  end

  it "doesn't block other saves without the flag" do
    user.assign_attributes(id_type: "passport", id_number: "R10772334", ninu: "")
    user.valid?
    expect(user.errors[:ninu]).to be_empty
  end

  it "builds the BonID's P#### from the NINU, so a new card doesn't change it" do
    user = create(:user, :with_address, id_type: :cin, id_number: "T1K2N8697", ninu: "0123454321")
    user.generate_bonid!
    expect(user.reload.bonid).to include("-P4321-")
  end
end
