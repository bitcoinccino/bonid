# frozen_string_literal: true

module PartnerPortal
  # "My profile": the signed-in person (not the organization, which is on the
  # Organization page). Name and phone are theirs to edit; the login email is
  # shown read-only. Password change only for partner admins: agents sign in
  # with an email code and have no password.
  class AccountController < PartnerPortal::BaseController
    def show
      @user = current_partner_admin
    end

    def update
      @user = current_partner_admin
      attrs = params.require(:user).permit(:first_name, :last_name, :phone, :preferred_locale)
      attrs.delete(:preferred_locale) unless User::CITIZEN_LOCALES.include?(attrs[:preferred_locale].to_s)
      if @user.update(attrs)
        # Show the page in the language just saved
        I18n.locale = session[:lang] = @user.portal_locale
        redirect_to partner_portal_account_path(lang: I18n.locale), notice: "Profile updated."
      else
        flash.now[:alert] = "Please correct the errors below."
        render :show, status: :unprocessable_entity
      end
    end

    def password
      @user = current_partner_admin
      return redirect_to(partner_portal_account_path) unless @user.partner_admin?

      if @user.update_with_password(params.require(:user).permit(:current_password, :password, :password_confirmation))
        bypass_sign_in(@user, scope: :partner_admin) # stay signed in on this device
        PartnerAuditLog.create!(partner: @current_partner, event: "partner_admin_password_changed",
                                details: "Partner admin changed their password.", metadata: { partner_admin_id: @user.id })
        redirect_to partner_portal_account_path(anchor: "password"), notice: "Password changed."
      else
        @password_errors = @user.errors.full_messages
        @user.reload
        flash.now[:alert] = "Password not changed."
        render :show, status: :unprocessable_entity
      end
    end
  end
end
