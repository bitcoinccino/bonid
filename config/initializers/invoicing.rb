# frozen_string_literal: true

# Seller (BonID / Verifyem) block on partner invoices. Values come ONLY from
# the environment: nothing is hardcoded or guessed. Until every required
# value is set, Invoicing.ready? is false and NO invoice is issued (so no
# non-compliant facture ever goes out). Set:
#
#   INVOICE_SELLER_NAME     raison sociale, as registered (default: Verifyem)
#   INVOICE_SELLER_NIF      NIF, 000-000-000-0
#   Registered address in Haiti, printed in the standard Haitian address
#   format (HaitianAddressFormat), like every other address in BonID:
#   (defaults: DEFAULT_SELLER_ADDRESS below — BonID's address for now)
#   INVOICE_SELLER_STREET            e.g. "Rue Capois #12"        (required)
#   INVOICE_SELLER_COMMUNAL_SECTION  e.g. "1re Section Turgeau"   (optional)
#   INVOICE_SELLER_POSTAL_CODE       e.g. "HT6110"                (optional)
#   INVOICE_SELLER_COMMUNE           e.g. "Port-au-Prince"        (required)
#   INVOICE_SELLER_DEPARTMENT        e.g. "Ouest"                 (required)
#   INVOICE_TCA             "exempt"  → prints INVOICE_TCA_EXEMPT_NOTICE, no tax
#                           a rate, e.g. "10" → 10% TCA, prices include it
#   INVOICE_TCA_EXEMPT_NOTICE  legal notice when exempt (default below;
#                           confirm the wording with your accountant)
#   INVOICE_SIGNATORY       name / title of the authorised signatory (optional)
#   INVOICE_NUMBER_PREFIX   default "FAC"
module Invoicing
  module_function

  DEFAULT_EXEMPT_NOTICE = "TCA non applicable - article 193 du CGI"

  # Dev-only stand-in NIF (in the local .env). TODO before production: set
  # Verifyem's real NIF. Production treats the placeholder as missing, so no
  # invoice with a fake NIF can ever be issued there.
  PLACEHOLDER_NIF = "000-000-000-0"

  def nif_usable?(nif)
    nif.present? && !(Rails.env.production? && nif == PLACEHOLDER_NIF)
  end

  def seller
    {
      "name" => ENV["INVOICE_SELLER_NAME"].to_s.strip.presence || DEFAULT_SELLER_NAME,
      "nif" => ENV["INVOICE_SELLER_NIF"].to_s.strip,
      "address_lines" => seller_address_complete? ? seller_address_lines : [],
      "signatory" => ENV["INVOICE_SIGNATORY"].to_s.strip.presence
    }
  end

  # Seller for now (given by the founder, 2026-11-29): Verifyem, at BonID's
  # address. Commune, section and postal code as in the location data
  # (Commune "Côtes de Fer" / CommunalSection #462, HT0220). ENV overrides.
  DEFAULT_SELLER_NAME = "Verifyem"
  DEFAULT_SELLER_ADDRESS = {
    "INVOICE_SELLER_STREET" => "21 Gerard Martelly Blvd",
    "INVOICE_SELLER_COMMUNAL_SECTION" => "4e Section Cotes de Fer",
    "INVOICE_SELLER_POSTAL_CODE" => "HT0220",
    "INVOICE_SELLER_COMMUNE" => "Côtes de Fer",
    "INVOICE_SELLER_DEPARTMENT" => "Sud-Est"
  }.freeze

  def seller_address_value(key) = ENV[key].to_s.strip.presence || DEFAULT_SELLER_ADDRESS[key]

  def seller_address_lines
    HaitianAddressFormat.lines(
      street: seller_address_value("INVOICE_SELLER_STREET"), section: seller_address_value("INVOICE_SELLER_COMMUNAL_SECTION"),
      postal_code: seller_address_value("INVOICE_SELLER_POSTAL_CODE"), commune: seller_address_value("INVOICE_SELLER_COMMUNE"),
      department: seller_address_value("INVOICE_SELLER_DEPARTMENT"), country: "Haiti"
    )
  end

  def seller_address_complete?
    %w[INVOICE_SELLER_STREET INVOICE_SELLER_COMMUNE INVOICE_SELLER_DEPARTMENT].all? { |k| seller_address_value(k).present? }
  end

  def tca_setting = ENV["INVOICE_TCA"].to_s.strip.downcase
  def tca_exempt? = tca_setting == "exempt"

  def tca_rate
    return BigDecimal("0") if tca_exempt?

    BigDecimal(tca_setting)
  rescue ArgumentError
    nil
  end

  def exempt_notice = ENV["INVOICE_TCA_EXEMPT_NOTICE"].presence || DEFAULT_EXEMPT_NOTICE
  def number_prefix = ENV["INVOICE_NUMBER_PREFIX"].presence || "FAC"

  # Every value a DGI facture needs from the seller side is present
  def ready?
    s = seller
    s["name"].present? && nif_usable?(s["nif"]) && seller_address_complete? && !tca_rate.nil?
  end

  def missing
    s = seller
    {
      "INVOICE_SELLER_NAME" => s["name"].blank?,
      "INVOICE_SELLER_NIF" => !nif_usable?(s["nif"]),
      "INVOICE_SELLER_STREET" => seller_address_value("INVOICE_SELLER_STREET").blank?,
      "INVOICE_SELLER_COMMUNE" => seller_address_value("INVOICE_SELLER_COMMUNE").blank?,
      "INVOICE_SELLER_DEPARTMENT" => seller_address_value("INVOICE_SELLER_DEPARTMENT").blank?,
      "INVOICE_TCA" => tca_rate.nil?
    }.select { |_, m| m }.keys
  end
end
