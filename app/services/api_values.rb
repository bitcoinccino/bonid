# frozen_string_literal: true

# Canonical values for partner API responses. Citizens' records keep what
# was entered ("Haïtien", "male"); partners always get the same stable,
# language-independent values, whatever the request or citizen locale.
module ApiValues
  HAITIAN = %w[haitian haïtien haitien haïtienne haitienne ayisyen ayisyèn haitiano haitiana haiti haïti ht hti].freeze

  module_function

  # "male" / "M" / "masculin" → "M"; "female" / "F" / "féminin" → "F"; else nil
  def sex(value)
    case value.to_s.strip.downcase
    when "m", "male", "man", "masculin", "masculine", "gason" then "M"
    when "f", "female", "woman", "féminin", "feminin", "feminine", "fanm" then "F"
    end
  end

  # Any spelling of Haitian → "Haitian"; other nationalities unchanged
  def nationality(value)
    v = value.to_s.strip
    return nil if v.empty?

    HAITIAN.include?(v.downcase) ? "Haitian" : v
  end
end
