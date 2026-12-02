# frozen_string_literal: true

module PartnerPortal
  module PartnerAdmin
    class ProfilesController < PartnerPortal::BaseController
      layout "partner_portal/default"

      def edit
        @partner = @current_partner
        @address_on_file = @partner.address&.persisted?
        @partner.build_address(country: "Haiti") unless @partner.address
      end

      def update
        @partner = @current_partner
        @address_on_file = @partner.address&.persisted?

        if @partner.update(partner_params)
          redirect_to edit_partner_portal_partner_admin_profile_path, notice: "Organization details saved."
        else
          @partner.build_address(country: "Haiti") unless @partner.address
          flash.now[:alert] = "Please correct the errors below."
          render :edit, status: :unprocessable_entity
        end
      end

      private

      # Never name, email or sector/department_sector: department_sector
      # "cep" makes a partner the election authority (voter status on its
      # scans). The registered address is the partner's to keep current;
      # invoices keep a copy of it from when they were issued.
      def partner_params
        permitted = %i[contact_person phone_number website description logo unit_type unit_name]
        permitted << { address_attributes: %i[street_address postal_code department_id arrondissement_id
                                              commune_id communal_section_id] }
        attrs = params.require(:partner).permit(*permitted)
        if (addr = attrs[:address_attributes])
          # Left empty: save the rest without creating an address
          if addr.values_at(:department_id, :commune_id, :communal_section_id, :street_address).all?(&:blank?)
            attrs.delete(:address_attributes)
          else
            addr[:country] = "Haiti"
          end
        end
        attrs
      end
    end
  end
end
