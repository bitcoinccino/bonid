# frozen_string_literal: true

require "rails_helper"
require "csv"

# Verifications → Consents: readable scopes, last access, how it ended,
# search + status pills, Partner Admin disconnect and CSV.
RSpec.describe "Partner consent register", type: :request do
  let(:partner) do
    create(:partner, sector: "fintech", department_sector: "fintech", verified_at: Time.current,
                     guidelines_accepted_at: Time.current,
                     guidelines_version: PartnerPortal::GuidelinesAcceptanceController::CURRENT_VERSION)
  end
  let(:admin) do
    create(:user, partner: partner, first_name: "Ana", last_name: "Admin", guidelines_confirmed_at: Time.current)
      .tap { |u| u.add_role(:partner_admin) }
  end

  def grant!(first:, bonid:, **attrs)
    citizen = create(:user, first_name: first, last_name: "Test", bonid: bonid)
    create(:consent_grant, :approved, partner: partner, citizen: citizen,
                                      granted_scopes: %w[openid profile email identity:verify], **attrs)
  end

  def body = CGI.unescapeHTML(response.body)

  before { sign_in admin, scope: :partner_admin }

  it "shows readable scopes, last access, how each consent ended, and a pluralized footer" do
    grant!(first: "Davidson", bonid: "DL-1988-M-OU-P8697-C56", last_accessed_at: 2.hours.ago, access_count: 4)
    get partner_portal_verifications_path(tab: "consents", lang: "en")
    expect(body).to include("Name, date of birth and photo", "Email address", "Photo and face check",
                            %(title="identity:verify"), "about 2 hours ago", "4 calls",
                            "1 consent · 1 active", "DL-****-*-**-697C56")
    expect(body).not_to include(">openid<", "translation missing", "1 consents")
    expect(body).to match(%r{Consents\s*<span class="vh-tab-n">1</span>})
  end

  it "says who ended a revoked consent and when an expired one ended" do
    by_citizen = grant!(first: "Marie", bonid: "MJ-1990-F-OU-P1234-AAA111")
    by_citizen.revoke!(reason: "Citizen revoked from dashboard")
    grant!(first: "Paul", bonid: "PT-1990-M-OU-P1234-BBB222").update_columns(expires_at: Time.zone.local(2026, 3, 2, 12))
    get partner_portal_verifications_path(tab: "consents", lang: "en")
    expect(body).to include("By the citizen", "Ended 02 Mar 2026", "Never read")
  end

  it "filters by status with counts, and searches by name or BonID code" do
    grant!(first: "Davidson", bonid: "DL-1988-M-OU-P8697-C56")
    grant!(first: "Marie", bonid: "MJ-1990-F-OU-P1234-AAA111").revoke!
    get partner_portal_verifications_path(tab: "consents", status: "revoked", lang: "en")
    expect(body).to include("Marie Test")
    expect(body).not_to include("Davidson Test")
    expect(response.body).to match(%r{Active <span class="vh-fpill-n">1</span>})

    get partner_portal_verifications_path(tab: "consents", q: "697c56", lang: "en")
    expect(body).to include("Davidson Test")
    expect(body).not_to include("Marie Test")
    get partner_portal_verifications_path(tab: "consents", q: "mari", lang: "en")
    expect(body).to include("Marie Test")
    expect(body).not_to include("Davidson Test")
    get partner_portal_verifications_path(tab: "consents", q: "%", lang: "en")
    expect(body).to include("No consents match")
  end

  it "lets a Partner Admin disconnect a citizen: tokens die, citizen emailed, logged" do
    grant = grant!(first: "Davidson", bonid: "DL-1988-M-OU-P8697-C56")
    token = OauthAccessToken.create!(partner: partner, citizen: grant.citizen, scopes: %w[openid], expires_at: 1.hour.from_now)
    get partner_portal_verifications_path(tab: "consents", lang: "fr")
    expect(body).to include("Déconnecter", revoke_partner_portal_consent_path(grant))

    expect {
      patch revoke_partner_portal_consent_path(grant), params: { reason: "offboarded" }
    }.to have_enqueued_mail(Citizens::AccessMailer, :access_removed)
    expect(grant.reload).to be_revoked
    expect(grant.revoked_by_id).to eq(admin.id)
    expect(grant.metadata).to include("revoked_by" => "partner", "revoked_by_name" => "Ana Admin")
    expect(token.reload.revoked_at).to be_present
    expect(PartnerAuditLog.where(event: "consent_revoked").last.metadata).to include("revoked_by" => "partner", "staff_id" => admin.id)

    follow_redirect!
    expect(body).to include("Ana Admin")
    mail = Citizens::AccessMailer.with(grant: grant).access_removed
    expect(mail.html_part&.body&.to_s || mail.body.to_s).not_to include("Someone may be using your account")
  end

  it "can't disconnect another partner's citizen" do
    other = create(:consent_grant, :approved, partner: create(:partner))
    patch revoke_partner_portal_consent_path(other)
    expect(response).to have_http_status(:not_found)
    expect(other.reload).not_to be_revoked
  end

  it "won't disconnect a consent that already ended" do
    ended = grant!(first: "Paul", bonid: "PT-1990-M-OU-P1234-BBB222")
    ended.update_columns(expires_at: 1.day.ago)
    patch revoke_partner_portal_consent_path(ended)
    expect(ended.reload).not_to be_revoked
    expect(flash[:alert]).to eq("This consent has already ended.")
  end

  it "exports the register as CSV (masked, readable scopes) and logs it" do
    grant!(first: "Davidson", bonid: "DL-1988-M-OU-P8697-C56", last_accessed_at: 1.day.ago, access_count: 3)
    get partner_portal_verifications_path(tab: "consents", format: :csv, lang: "en")
    rows = CSV.parse(response.body)
    expect(rows.first).to include("Citizen", "BonID", "Allowed data", "API calls")
    expect(rows[1]).to include("Davidson Test", "DL-****-*-**-697C56", "Active", "3")
    expect(rows[1].join).not_to include("DL-1988")
    expect(PartnerAuditLog.where(event: "consents_exported").count).to eq(1)
  end
end
