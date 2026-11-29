# frozen_string_literal: true

# Billing was merged into Credits & Billing (/partner_portal/credits, tab
# "payments"). Kept as a permanent redirect: API 402 responses send
# partners to top_up_url "/partner_portal/billing" (PlanEnforceable), and
# old bookmarks and emails may too.
class PartnerPortal::BillingController < PartnerPortal::BaseController
  # GET /partner_portal/billing
  def show
    redirect_to partner_portal_credits_path(tab: "payments", **params.permit(:status, :method, :lang).to_h.symbolize_keys),
                status: :moved_permanently
  end

  # GET /partner_portal/billing/history
  def history
    redirect_to partner_portal_credits_path(tab: "payments", **params.permit(:lang).to_h.symbolize_keys),
                status: :moved_permanently
  end
end
