# frozen_string_literal: true

require "rails_helper"

# Citizen approvals page: Pending by default, and no code route to approve a
# request that needs the face check (with the reason shown instead).
RSpec.describe "Citizen approval requests page", type: :request do
  let(:citizen) { create(:user, :with_address, :identity_verified) }
  let(:partner) { create(:partner, :approved, name: "Zèllus") }
  before { sign_in citizen }

  # The portal renders in the citizen's saved language (Kreyòl by default)
  def ht(key, **opts) = ERB::Util.html_escape(I18n.t(key, locale: :ht, **opts))

  def consent(scopes:, type: "kyc_check", status: :pending)
    TransactionConsent.create!(citizen: citizen, partner: partner, transaction_type: type, scopes: scopes).tap do |c|
      c.update_columns(status: TransactionConsent.statuses[status], decided_at: (Time.current unless status == :pending))
    end
  end

  it "lists only pending requests when no filter is picked" do
    pending  = consent(scopes: %w[profile])
    approved = consent(scopes: %w[profile], status: :approved)

    get "/citizens/transaction_consents"
    expect(response.body).to include("consent-#{pending.consent_token}")
    expect(response.body).not_to include("consent-#{approved.consent_token}")
  end

  describe "status tabs" do
    let!(:by_status) do
      %i[pending approved denied expired].index_with { |st| consent(scopes: %w[profile], status: st) }
    end

    %w[pending approved denied expired].each do |tab|
      it "#{tab} lists only #{tab} requests" do
        get "/citizens/transaction_consents", params: { status: tab }
        by_status.each do |st, c|
          if st.to_s == tab
            expect(response.body).to include("consent-#{c.consent_token}"), "#{tab} tab is missing its own request"
          else
            expect(response.body).not_to include("consent-#{c.consent_token}"), "#{tab} tab shows a #{st} request"
          end
        end
      end
    end

    it "shows no other requests when the tab is empty" do
      by_status[:pending].destroy

      get "/citizens/transaction_consents"
      by_status.except(:pending).each_value do |c|
        expect(response.body).not_to include("consent-#{c.consent_token}")
      end
      expect(response.body).to include(ht("transaction_consents.empty.caught_up_title"))
    end
  end

  it "hides the code link and says why when the face check is required" do
    c = consent(scopes: %w[profile identity:verify])

    get "/citizens/transaction_consents"
    card = response.body[/consent-#{c.consent_token}.*?<\/turbo-frame>/m]
    expect(card).to include(ht("transaction_consents.face_check_reason.identity_verify", partner: "Zèllus"))
    expect(card).not_to include(ht("transaction_consents.use_code_instead"))
  end

  it "offers the code link for a routine request" do
    c = consent(scopes: %w[profile address])

    get "/citizens/transaction_consents"
    card = response.body[/consent-#{c.consent_token}.*?<\/turbo-frame>/m]
    expect(card).to include(ht("transaction_consents.use_code_instead"))
    expect(card).to include(ht("transaction_consents.purpose.account"))
  end
end
