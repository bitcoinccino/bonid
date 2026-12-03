# frozen_string_literal: true

module PartnerPortal
  module TeamHelper
    # The Team page never falls back to the email (User#full_name does), or
    # the masked email next to it would be pointless.
    def team_member_name(user)
      name = [ user.first_name, user.middle_name, user.last_name ].compact_blank.join(" ")
      return name if name.present?

      key = user.has_role?(:partner_admin) ? :name_fallback_admin : :name_fallback
      t("partner_portal.team_page.#{key}")
    end
  end
end
