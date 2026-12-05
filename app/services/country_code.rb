# frozen_string_literal: true

# Two-letter ISO 3166-1 code for a country given by code or by name in
# any language ("United States", "États-Unis", "Haïti", "us") → "US", "HT".
# nil when it can't be identified (never a made-up code like "OTHER").
module CountryCode
  module_function

  def normalize(value)
    text = value.to_s.strip
    return nil if text.blank?

    country = (ISO3166::Country[text.upcase] if text.length == 2) ||
              ISO3166::Country.find_country_by_any_name(text)
    country&.alpha2
  end
end
