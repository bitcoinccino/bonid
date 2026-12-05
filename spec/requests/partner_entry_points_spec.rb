# frozen_string_literal: true

require "rails_helper"

# The main navbar has no login links; partners reach their portal from the
# footer or the partner application page.
RSpec.describe "Partner entry points", type: :request do
  it "the footer links to partner login and the partner application" do
    get root_path
    footer = response.body[%r{<footer.*?</footer>}m]

    expect(footer).to include(partners_login_path, new_partner_path)
    expect(footer).to include("Partner Login", "Become a Partner")
  end

  it "titles the partner application page in the visitor's language" do
    { "en" => "Become a Partner — BonID", "fr" => "Devenir partenaire — BonID", "ht" => "Vin yon Patnè — BonID" }.each do |lang, title|
      get new_partner_path(lang: lang)
      expect(CGI.unescapeHTML(response.body)).to include("<title>#{title}</title>")
    end
  end

  it "the navbar's Products menu links to the partner application and partner login" do
    get root_path(lang: "en")
    menu = response.body[%r{<ul class="dropdown-menu bonid-dropdown">.*?</ul>}m]
    expect(menu).to include(%(href="#{new_partner_path}"), %(href="#{partners_login_path}"), "Partner Login")
    expect(menu).not_to include('data-enskri="business"')
  end

  it "the partner application page no longer carries its own login line" do
    get new_partner_path
    expect(response).to have_http_status(:ok)
    expect(response.body).not_to include("Already a partner?")
  end
end
