# frozen_string_literal: true

# ==========================================================================
# BonGouvHelper — View helpers for BonGouv verification pages.
# ==========================================================================
module BongouvHelper
  # Mask citizen name for public verification page.
  # "Diaphnie Casimir" → "D*** C***"
  def mask_name(first_name, last_name)
    masked_first = first_name.present? ? "#{first_name[0]}#{'*' * [ first_name.length - 1, 3 ].min}" : "***"
    masked_last  = last_name.present?  ? "#{last_name[0]}#{'*' * [ last_name.length - 1, 3 ].min}"  : "***"
    "#{masked_first} #{masked_last}"
  end

  # Heavier masking for public pages: same shape as the citizen dashboard
  # (citizen_masked_bonid) but only the last 4 characters.
  #   "DL-1988-M-OU-P8697XDS" → "DL-****-*-**-**7XDS"
  def mask_bonid_public(bonid)
    return "—" if bonid.blank?

    stripped = bonid.to_s.delete("-")
    return "****" if stripped.length < 8

    "#{stripped[0..1]}-****-*-**-**#{stripped.last(4)}"
  end
end
