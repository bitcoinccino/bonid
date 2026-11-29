# frozen_string_literal: true

require "rails_helper"

# Partner applications stay open to anyone (no invite code). The gates are:
# email verification before approval, a webmail flag for admin review, and
# bot checks on the public form.
RSpec.describe "Partner application gates", type: :request do
  describe "admin approval" do
    include Devise::Test::IntegrationHelpers

    before do
      sign_in create(:admin_user), scope: :admin_user
      allow_any_instance_of(Admin::PartnersController).to receive(:ensure_guidelines_confirmed).and_return(true)
    end

    it "refuses to approve until the applicant has confirmed their email" do
      partner = create(:partner, status: "pending", email_verified_at: nil)
      expect_any_instance_of(PartnerSetupService).not_to receive(:approve!)

      post approve_admin_partner_path(partner.uuid)

      expect(response).to redirect_to(admin_partner_path(partner.uuid))
      expect(flash[:alert]).to include("hasn't confirmed their email")
      expect(partner.reload.status).to eq("pending")
    end
  end

  describe "webmail flag" do
    it "flags consumer mailboxes, not institutional domains" do
      expect(Partner.new(email: "Director@Gmail.com").free_webmail_email?).to be(true)
      expect(Partner.new(email: "ops@yahoo.fr").free_webmail_email?).to be(true)
      expect(Partner.new(email: "admin@unibank.ht").free_webmail_email?).to be(false)
    end
  end

  describe "public form bot checks" do
    it "renders the honeypot and timestamp on /partners/new" do
      get new_partner_path
      expect(response.body).to include('name="website_url"', 'name="form_ts"')
    end

    it "silently drops a submission with the honeypot filled" do
      expect {
        post partners_path, params: { website_url: "http://spam.example", partner: { name: "Spam Co" } }
      }.not_to change(Partner, :count)
      expect(response).to redirect_to(partners_path)
    end

    it "silently drops a submission sent faster than a person could type" do
      expect {
        post partners_path, params: { form_ts: Time.current.to_i, partner: { name: "Fast Bot" } }
      }.not_to change(Partner, :count)
      expect(response).to redirect_to(partners_path)
    end
  end
end
