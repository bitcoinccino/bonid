# frozen_string_literal: true

# Validates the two numbers a Haitian ID profile holds:
#
# - NINU (Numéro d'Identification National Unique): 10 digits, printed on
#   the CIN, the same for life across every new card. Required for a CIN,
#   optional for a passport (.ninu_required?). It ties one person to one
#   BonID. Checked with .valid_ninu?.
# - The document's own number (.valid? with the id type), which identifies
#   the physical document and changes with each new one:
#     CIN card: 9 letters/digits (e.g. T1K2N8697)
#     Passport: 6-9 letters/digits (e.g. R10772334)
#
class CinNumberValidator
  # NINU — 10-digit Numéro d'Identification National Unique.
  NINU_FORMAT = /\A\d{10}\z/

  # Number printed on the CIN card — 9 letters/digits (e.g. T1K2N8697).
  CIN_CARD_FORMAT = /\A[A-Z0-9]{9}\z/i

  # Haitian passport — alphanumeric, 6–9 characters
  PASSPORT_FORMAT = /\A[A-Z0-9]{6,9}\z/i

  CIN_ERROR = "Nimewo kat CIN pa valid. Antre nimewo 9 karaktè ki sou kat la (egz. T1K2N8697)."

  # Validate a document number against the expected format for the given ID type.
  # Strips dashes and spaces before checking.
  def self.valid?(number, id_type)
    return false if number.blank?

    cleaned = normalize(number)

    case id_type.to_s
    when "cin"
      cleaned.match?(CIN_CARD_FORMAT)
    when "passport"
      cleaned.match?(PASSPORT_FORMAT)
    else
      true # Other ID types: no format validation yet
    end
  end

  # Returns a human-readable label for the CIN generation.
  def self.format_label(number)
    case generation(number)
    when :ninu then "NINU (10 chif)"
    when :cin_card then "Kat CIN (9 karaktè)"
    else number.blank? ? "Unknown" : "Enkoni"
    end
  end

  # Returns the CIN generation as a symbol for programmatic use.
  def self.generation(number)
    return nil if number.blank?

    cleaned = normalize(number)
    return :ninu if cleaned.match?(NINU_FORMAT)
    return :cin_card if cleaned.match?(CIN_CARD_FORMAT)

    nil
  end

  # NINU rule: required for a CIN, optional for a passport (minors and
  # some diaspora holders have a passport but no CIN). When given, it must
  # be 10 digits and is unique per person either way.
  def self.ninu_required?(id_type)
    id_type.to_s == "cin"
  end

  # The 10-digit NINU, with or without separators.
  def self.valid_ninu?(number)
    normalize(number).match?(NINU_FORMAT)
  end

  # Strip dashes, spaces, and dots from the number.
  def self.normalize(number)
    number.to_s.gsub(/[-\s.]/, "")
  end
end
