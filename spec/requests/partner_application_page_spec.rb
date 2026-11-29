# frozen_string_literal: true

require "rails_helper"

# /partners/new: translated, links go somewhere real, required fields first.
RSpec.describe "Partner application page", type: :request do
  def body = CGI.unescapeHTML(response.body)

  it "renders fully in French" do
    get new_partner_path(lang: "fr")
    expect(body).to include('<html lang="fr"', "Rejoignez le réseau de partenaires BonID", "Demande de partenariat", "pas une pièce d’identité officielle",
                            "Nom de l’organisation ou de l’unité", "Personne de contact", "E-mail professionnel",
                            "Choisissez votre secteur", "Envoyer la demande", "Retour à BonID", "(Facultatif)")
    expect(body).not_to include("Join the BonID Partner Network", "Submit Application", "Contact Person", "Select your sector")
    expect(body).not_to include("nationale d’Haïti", "garanties par l’État", "Adoptée par")
  end

  it "renders in Kreyòl, with translated sector names and use cases" do
    get new_partner_path(lang: "ht")
    expect(body).to include('<html lang="ht"', "Aplikasyon Patnè", "Voye aplikasyon an", "Moun pou kontakte")
    use_cases = JSON.parse(response.body[%r{<script id="use-cases-json"[^>]*>(.*?)</script>}m, 1])
    expect(use_cases["pnh"]).to include([ "Warrant check", "Verifikasyon manda" ])
  end

  it "links Terms and Privacy to the real pages, and Log in / back home" do
    get new_partner_path(lang: "en")
    form = body[%r{<form.*</form>}m]
    expect(form).to include(%(href="#{terms_path}"), %(href="#{privacy_path}"))
    expect(form).not_to include('href="#"')
    expect(body).to include(%(href="#{partners_login_path}"), %(href="#{root_path}"))
  end

  it "lists required fields first and optional ones last" do
    get new_partner_path(lang: "en")
    order = %w[partner_name partner_department_sector partner_contact_person partner_email partner_phone_number
               partner_use_cases partner_description partner_website partner_logo terms_accepted]
    positions = order.map { |id| body.index(%(id="#{id}")) }
    expect(positions).to all(be_present)
    expect(positions).to eq(positions.sort)
  end

  it "shows translated errors when the application can't be saved" do
    post partners_path(lang: "fr"), params: { partner: { name: "" } }
    expect(response).to have_http_status(:unprocessable_entity)
    expect(body).to include("ont empêché l’envoi de votre demande", "Nom de l’organisation ou de l’unité doit être rempli(e)")
    expect(body).not_to include("must be accepted")
  end

  describe "use cases per sector" do
    it "gives each sector its own list, falling back to the generic one" do
      expect(PartnerUseCases.for_sector("commercial_bank")).to include("Account Opening", "Loan Application Verification")
      expect(PartnerUseCases.for_sector("hospital")).to include("Patient intake")
      expect(PartnerUseCases.for_sector("embassy")).to include("Visa application identity checks")
      expect(PartnerUseCases.for_sector("medical_insurance")).to include("Claims Verification")
      expect(PartnerUseCases.for_sector("pnh")).to include("Warrant check")
      expect(PartnerUseCases.for_sector("dgi")).to eq(PartnerUseCases::USE_CASES["default"])
    end

    it "ships a list for every sector value to the form" do
      get new_partner_path(lang: "fr")
      use_cases = JSON.parse(response.body[%r{<script id="use-cases-json"[^>]*>(.*?)</script>}m, 1])
      expect(use_cases.keys).to include(*PartnerSectorConstants::SECTORS.values.flatten, "default")
      expect(use_cases["commercial_bank"]).to include([ "Account Opening", "Ouverture de compte" ])
    end
  end

  describe "required fields" do
    let(:valid) do
      { name: "Unibank", contact_person: "Marie Joseph", email: "ops@unibank.example",
        phone_number: "+509 3456 7890", department_sector: "commercial_bank", terms_accepted: "1" }
    end

    def apply(attrs) = post(partners_path(lang: "en"), params: { partner: attrs })

    it "accepts a complete application" do
      expect { apply(valid) }.to change(Partner, :count).by(1)
      expect(response).to redirect_to(partners_path)
    end

    it "rejects a missing contact, email, phone or sector" do
      %i[contact_person email phone_number department_sector].each do |field|
        expect { apply(valid.merge(field => "")) }.not_to change(Partner, :count)
        expect(response).to have_http_status(:unprocessable_entity)
      end
    end

    it "rejects a malformed email" do
      expect { apply(valid.merge(email: "not-an-email")) }.not_to change(Partner, :count)
    end

    it "requires the unit for PNH and the country for embassies" do
      expect { apply(valid.merge(department_sector: "pnh")) }.not_to change(Partner, :count)
      expect(CGI.unescapeHTML(response.body)).to include("Unit Type", "Unit Name")
      expect { apply(valid.merge(department_sector: "pnh", unit_type: "UDMO", unit_name: "UDMO Ouest")) }.to change(Partner, :count).by(1)

      expect { apply(valid.merge(email: "c@embassy.example", department_sector: "embassy")) }.not_to change(Partner, :count)
      expect { apply(valid.merge(email: "c@embassy.example", department_sector: "embassy", country: "US")) }.to change(Partner, :count).by(1)
    end

    it "asks for details when the use case is Other" do
      expect { apply(valid.merge(use_cases: [ "Other" ])) }.not_to change(Partner, :count)
      expect { apply(valid.merge(use_cases: [ "Other" ], other_use_case: "Payroll checks")) }.to change(Partner, :count).by(1)
      expect(Partner.order(:id).last.use_cases).to eq([ "Other" ])
    end

    it "saves the single use case the form sends, and allows a second org with the same name" do
      apply(valid.merge(use_cases: "Account Opening"))
      apply(valid.merge(email: "other@unibank.example", use_cases: "KYC"))
      first, second = Partner.order(:id).last(2)
      expect([ first.use_cases, second.use_cases ]).to eq([ [ "Account Opening" ], [ "KYC" ] ])
      expect(second.slug).to start_with("unibank-")
    end

    it "names the missing fields in Kreyòl" do
      post partners_path(lang: "ht"), params: { partner: valid.merge(contact_person: "", phone_number: "") }
      expect(CGI.unescapeHTML(response.body)).to include("Moun pou kontakte pa ka vid", "Nimewo telefòn pa ka vid")
    end
  end
end
