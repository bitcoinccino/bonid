# frozen_string_literal: true

require "rails_helper"

# "Mes élections" page for a citizen who is already registered: hero with
# status + voter number, "where & when", receipt actions, verification +
# collapsed history / administrative details.
RSpec.describe "Election registration page — registered state", type: :request do
  let!(:citizen)  { create(:user, is_diaspora: false, preferred_locale: "fr") }
  let!(:election) { create(:bonvote_election) }
  let!(:record) do
    create(:voter_eligibility_record, bonvote_election: election, user: citizen,
           registered_at: Time.zone.local(2026, 4, 20, 11, 2))
  end

  before do
    sign_in citizen, scope: :citizen
    get citizens_election_enrollment_path
  end

  it "shows the banner: election and registered status, with voter number and copy" do
    expect(response).to have_http_status(:ok)
    banner = response.body[%r{<header class="voter-pass__banner">.*?</header>}m]
    expect(banner).to include(CGI.escapeHTML(I18n.with_locale(:fr) { election.display_title }))
    expect(banner).to include(CGI.escapeHTML(I18n.t("citizen_portal.election.enrollment.registered_title", locale: :fr)))
    expect(response.body).to include(record.voter_reference)
    expect(response.body).to include("voter-id-card__copy")
  end

  it "shows the election name only once and describes the page in the subtitle" do
    expect(response.body.scan(CGI.escapeHTML(I18n.with_locale(:fr) { election.display_title })).size).to eq(1)
    expect(response.body).to include(CGI.escapeHTML(I18n.t("citizen_portal.election.enrollment.registered_subtitle", locale: :fr)))
  end

  it "keeps everything in one card, in four zones, with the accordions last" do
    card = response.body[%r{<article class="voter-pass mb-3">.*?</article>}m]
    zones = [
      "voter-pass__banner",
      record.voter_reference,
      CGI.escapeHTML(I18n.t("citizen_portal.election.enrollment.where_when", locale: :fr)),
      "voter-pass__accordions"
    ]
    expect(zones.map { |z| card.index(z) }).to all(be_present)
    expect(zones.map { |z| card.index(z) }).to eq(zones.map { |z| card.index(z) }.sort)

    summaries = card.scan(%r{<summary>([^<]+)</summary>}).flatten
    expect(summaries).to eq(%w[admin_details security_title history].map { |k| CGI.unescapeHTML(CGI.escapeHTML(I18n.t("citizen_portal.election.enrollment.#{k}", locale: :fr))) })
    expect(response.body).not_to include(%(class="voter-verify-card mb-4"))
    expect(response.body).not_to include("voter-action-bar")
  end

  it "puts print, download and view QR, in that order, behind the ⋯ menu" do
    menu = response.body[%r{<ul class="dropdown-menu dropdown-menu-end voter-pass__menu-list">.*?</ul>}m]
    labels = %w[menu_print menu_download menu_qr].map { |k| CGI.escapeHTML(I18n.t("citizen_portal.election.enrollment.#{k}", locale: :fr)) }
    expect(labels.map { |l| menu.index(l) }).to eq(labels.map { |l| menu.index(l) }.sort)
    expect(menu).to include("ri-printer-line", "ri-download-2-line", "ri-qr-code-line")
    expect(response.body).to include('id="voter-qr-modal"')
  end
end
