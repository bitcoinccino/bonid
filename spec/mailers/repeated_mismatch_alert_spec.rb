# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Repeated identity mismatch emails" do
  let(:submission) { create(:identity_submission, :approved) }
  let(:user) { submission.user }

  %w[ht fr en].each do |locale|
    it "tells the citizen in #{locale} without naming the partner" do
      allow(user).to receive(:portal_locale).and_return(locale)
      mail = Citizens::SecurityMailer.repeated_mismatch_alert(user: user, attempts: 3)

      expect(mail.to).to eq([ user.email ])
      expect(mail.subject).to eq(I18n.t("mailers.security.repeated_mismatch.subject", locale: locale))
      expect(mail.body.encoded).to include("3", "support@verifyem.ht")
      expect(mail.body.encoded).not_to include("translation missing")
    end
  end

  it "asks admins to review, listing the partners" do
    create(:admin_user)
    partner = create(:partner, name: "Banque Test")
    mail = Admin::AdminMailer.repeated_mismatch_alert(submission: submission, attempts: 3, partner_ids: [ partner.id ])

    expect(mail.subject).to include("3 failed identity checks")
    expect(mail.body.encoded).to include("Banque Test", "Review Submission")
  end
end
