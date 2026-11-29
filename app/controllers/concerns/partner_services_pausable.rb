# frozen_string_literal: true

# Partner side of the v1 Services pause (same switch as the citizen side:
# CITIZEN_SERVICES_ENABLED, see CitizenServicesPausable). While paused, the
# partner Services builder and the Submissions review queue redirect to the
# dashboard; v1 is identity verification only.
module PartnerServicesPausable
  extend ActiveSupport::Concern

  included do
    before_action :ensure_partner_services_enabled!
  end

  private

  def ensure_partner_services_enabled!
    return if CitizenServicesPausable.enabled?

    redirect_to partner_portal_dashboard_path, status: :see_other
  end
end
