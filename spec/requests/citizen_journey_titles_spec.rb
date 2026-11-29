# frozen_string_literal: true

require "rails_helper"

# Browser-tab titles along the citizen journey, in the visitor's language,
# all ending in "BonID" (landing leads with it).
RSpec.describe "Citizen journey page titles", type: :request do
  let(:launched_commune) { (Commune.first || create(:commune)).tap { |c| c.update!(code: "HT0112", launched: true) } }

  def title = CGI.unescapeHTML(response.body[%r{<title>(.*?)</title>}m, 1].to_s).strip

  {
    "en" => { home: "BonID — Verify Once. Verify Anywhere.", login: "Log in to BonID", signup: "Create Your BonID" },
    "fr" => { home: "BonID — Vérifiez une fois. Vérifiez partout.", login: "Se connecter à BonID", signup: "Créez votre BonID" },
    "ht" => { home: "BonID — Verifye yon fwa. Verifye tout kote.", login: "Konekte sou BonID", signup: "Kreye BonID Ou" }
  }.each do |lang, titles|
    it "titles landing, login and signup in #{lang}" do
      get root_path(lang: lang)
      expect(title).to eq(titles[:home])

      get login_path(lang: lang)
      expect(title).to eq(titles[:login])

      get signup_path(lang: lang, commune: launched_commune.code)
      expect(title).to eq(titles[:signup])
    end
  end

  it "titles the citizen dashboard in the citizen's language" do
    sign_in create(:user, is_diaspora: false), scope: :citizen
    get citizens_dashboard_path
    expect(title).to eq("Akèy — BonID")
  end

  it "titles other portal pages from their own translated heading" do
    sign_in create(:user, is_diaspora: false), scope: :citizen
    { citizens_settings_path => "Paramèt — BonID", citizens_activity_path => "Aktivite — BonID" }.each do |path, expected|
      get path
      expect(title).to eq(expected)
    end
  end
end
