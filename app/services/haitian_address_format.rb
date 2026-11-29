# frozen_string_literal: true

# One way to write a Haitian address everywhere (scan result cards, invoice
# seller + buyer), in international (UPU) postal order, country alone last
# and no comma after the postal code:
#   Rue Rebbeca #12
#   6e Section La Fosse
#   HT6180 TABARRE, OUEST
#   HAITI
module HaitianAddressFormat
  module_function

  # From plain parts. Returns the non-empty lines.
  def lines(street: nil, locality: nil, section: nil, postal_code: nil, commune: nil, department: nil, country: nil)
    street_line = [ street, locality ].map { |v| v.to_s.strip }.reject(&:empty?).uniq.join(", ")
    postal_line = [ postal_code.to_s.strip.upcase, commune.to_s.strip.upcase ].reject(&:empty?).join(" ")
    locality_line = [ postal_line, department.to_s.strip.upcase ].reject(&:empty?).join(", ")
    country_line = (country.to_s.strip.presence || "Haiti").upcase

    [ street_line, section.to_s.strip, locality_line, country_line ].reject(&:empty?)
  end

  # From an Address record (citizens, partners)
  def lines_for(addr)
    return [] unless addr

    lines(street: addr.street_address, locality: addr.try(:locality), section: addr.communal_section&.name,
          postal_code: addr.postal_code, commune: addr.commune&.name, department: addr.department&.name,
          country: addr.country)
  end
end
