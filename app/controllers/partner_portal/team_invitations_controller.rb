# frozen_string_literal: true

# PartnerPortal::TeamInvitationsController
# =========================================
# Handles the acceptance side of team invitations.
# When a user clicks "Aksepte Envitasyon" in the email, they land here.
#
# Flow:
#   1. User clicks link with ?invitation_token=xxx
#   2. GET  /team/invitation/accept → show acceptance page
#   3. PUT  /team/invitation/accept → accept invitation, set password if needed
#   4. Redirect to partner portal dashboard

class PartnerPortal::TeamInvitationsController < ApplicationController
  layout "citizen_auth"
  before_action :find_user_by_token

  # GET /team/invitation/accept?invitation_token=xxx
  def show
    # Render acceptance form (password setup if needed)
  end

  # PUT /team/invitation/accept
  def update
    submitted_password = params.dig(:user, :password)
    if @user.encrypted_password.blank? || submitted_password.present?
      unless @user.update(password_params)
        flash.now[:alert] = @user.errors.full_messages.join(", ")
        return render :show, status: :unprocessable_entity
      end
    end

    @user.update!(invitation_accepted_at: Time.current)

    # A new person on this browser: start a clean session (only the language
    # carries over). Opening the link where the inviting admin, or anyone
    # else, was signed in used to stack a second sign-in on their session
    # and overflow the 4 KB session cookie (CookieOverflow).
    lang = session[:lang]
    reset_session
    session[:lang] = lang if lang.present?

    # Admins go straight into the Partner Portal. Agents sign in to the
    # Agent portal with an email code, so no sign-in here. (This used to
    # sign everyone in to the citizen scope, which neither portal uses.)
    sign_in(:partner_admin, @user) if partner_admin_invitee?

    # Audit — route through log! so plain-User invitees (unified BonID
    # invite path → rolify, no STI promotion) don't trip the admin_user
    # AssociationTypeMismatch. The factory guards is_a?(AdminUser).
    PartnerAuditLog.log!(
      @user.partner,
      @user,
      "team_invitation_accepted",
      email: @user.email,
      name:  @user.full_name,
      ip:    request.remote_ip
    )

    flash[:notice] = t("partner_portal.invitation.welcome", partner: @user.partner&.name)
    redirect_to after_accept_path
  end

  private

  def find_user_by_token
    token = params[:invitation_token]
    return redirect_with_error unless token.present?

    # Devise stores a digested version of the token
    digested = Devise.token_generator.digest(User, :invitation_token, token)
    @user = User.find_by(invitation_token: digested)

    return redirect_with_error unless @user
    # Links expire (the Team page shows "Expires in X days"; Resend makes a new one)
    return redirect_with_error if @user.invitation_accepted_at.nil? && TeamInvitationService.expired?(@user)

    @raw_token = token
  end

  def password_params
    params.require(:user).permit(:password, :password_confirmation)
  end

  def redirect_with_error
    flash[:alert] = t("partner_portal.invitation.invalid")
    redirect_to root_path
  end

  # Where the new member signs in. Agents (agent, teller, surveyor, notary)
  # use the Agent portal with an email code; admins the Partner Portal with
  # a password. Sending agents to the partner dashboard bounced them to a
  # password sign-in they can't pass.
  def partner_admin_invitee?
    @user.has_role?(:partner_admin)
  end

  def after_accept_path
    return ajan_otp_sign_in_path unless partner_admin_invitee?

    sector = @user.partner&.department_sector || @user.partner&.sector
    case sector&.downcase
    when "pnh", "law_enforcement"
      partner_portal_law_enforcement_dashboard_path
    else
      partner_portal_dashboard_path
    end
  rescue
    root_path
  end
end
