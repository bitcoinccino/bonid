# frozen_string_literal: true

require "rails_helper"

# Profile wizard: a CIN needs the 10-digit NINU next to the card number; a
# passport may leave it empty, but a NINU given must be 10 digits. Other
# saves (no enforce flag) stay unaffected.
RSpec.describe User, "NINU on the profile wizard", type: :model do
  let(:user) { create(:user) }

  %w[cin passport].each do |type|
    context "with a #{type}" do
      before do
        user.assign_attributes(id_type: type, id_number: type == "cin" ? "T1K2N8697" : "R10772334")
        user.enforce_ninu = true
      end

      if type == "cin"
        it "requires the NINU" do
          user.ninu = ""
          expect(user).not_to be_valid
          expect(user.errors[:ninu]).to include(I18n.t("alerts.validation.user.ninu_required"))
        end
      else
        it "accepts an empty NINU" do
          user.ninu = ""
          expect(user).to be_valid
          expect(user.ninu).to be_nil
        end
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

RSpec.describe User, "issuer follows the ID type", type: :model do
  it "sets ONI for a CIN and DIE for a passport on wizard saves" do
    user = create(:user)
    user.assign_attributes(id_type: "cin", id_number: "T1K2N8697", ninu: "0123456789", document_issuer: "Other", enforce_ninu: true)
    user.valid?
    expect(user.document_issuer).to eq(DocumentIssuers.for(:cin))

    user.assign_attributes(id_type: "passport", id_number: "R10772334")
    user.valid?
    expect(user.document_issuer).to eq("Direction de l’Immigration et de l’Émigration (DIE)")
  end
end
