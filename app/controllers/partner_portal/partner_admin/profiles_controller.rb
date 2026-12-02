# frozen_string_literal: true

module PartnerPortal
  module PartnerAdmin
    class ProfilesController < PartnerPortal::BaseController
      layout "partner_portal/default"

      def edit
        @partner = @current_partner
        @partner.build_address unless @partner.address
      end

      def update
        @partner = @current_partner

        if @partner.update(partner_params)
          redirect_to PartnerPortalRouter.dashboard_path_for(current_partner_admin),
                      notice: "Your profile has been updated successfully."
        else
          flash.now[:alert] = "Please correct the errors below."
          render :edit, status: :unprocessable_entity
        end
      end

      private

      # What BonID verified at approval stays out of the partner's hands:
      # name, email, address (printed on invoices) and sector/department_sector
      # (department_sector "cep" makes a partner the election authority and
      # shows voter status on its scans). Changes go through BonID support.
      def partner_params
        params.require(:partner).permit(
          :contact_person,
          :phone_number,
          :website,
          :description,
          :logo,
          :unit_type,
          :unit_name
        )
      end
    end
  end
end
