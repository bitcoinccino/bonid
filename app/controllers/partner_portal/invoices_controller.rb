# frozen_string_literal: true

module PartnerPortal
  # A facture for one of this partner's completed top-ups: opens in the
  # browser's PDF viewer; ?download=1 saves it instead.
  class InvoicesController < PartnerPortal::BaseController
    before_action :authenticate_partner_admin!

    # GET /partner_portal/invoices/:id(.pdf)
    def show
      invoice = @current_partner.invoices.find(params[:id])
      send_data InvoicePdf.new(invoice).render,
                filename: invoice.filename, type: "application/pdf",
                disposition: params[:download].present? ? "attachment" : "inline"
    rescue ActiveRecord::RecordNotFound
      redirect_to partner_portal_credits_path(tab: "payments"), alert: "Facture introuvable."
    end
  end
end
