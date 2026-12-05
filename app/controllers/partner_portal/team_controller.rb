# frozen_string_literal: true

# PartnerPortal::TeamController
# ==============================
# Unified team management for ALL partner sectors EXCEPT law enforcement.
# PNH uses their own officer invitation flow (ranks, units, badges).
#
# Universal rule: every invitee MUST have a verified BonID.
# Lookup by last 6 chars of BonID — name + email auto-pulled from verified record.
# No email input = no spoofing.
#
# Authorization matrix:
#   partner_admin  → can invite, assign roles, suspend, reactivate, revoke anyone except self
#   *_supervisor   → can suspend and reactivate agents/tellers in their sector (NOT admins)
#   agents/tellers → can only view team list
#
# Actions:
#   GET    /partner_portal/team               → index       (list team members)
#   GET    /partner_portal/team/new           → new         (invite form — BonID last 6)
#   POST   /partner_portal/team/lookup        → lookup      (preview user before invite)
#   POST   /partner_portal/team               → create      (send invitation)
#   PATCH  /partner_portal/team/:id/suspend   → suspend     (deactivate member access)
#   PATCH  /partner_portal/team/:id/reactivate→ reactivate  (restore member access)
#   PATCH  /partner_portal/team/:id/role      → update_role (reassign member role)
#   DELETE /partner_portal/team/:id           → destroy     (revoke access entirely)

module PartnerPortal
  class TeamController < PartnerPortal::BaseController
    INVITE_HIDDEN_ROLES = %w[partner_supervisor bank_supervisor].freeze

    before_action :set_partner_alias
    before_action :redirect_law_enforcement
    before_action :set_member, only: [ :destroy, :suspend, :reactivate, :update_role, :resend_invite, :cancel_invite ]
    before_action :require_admin!, only: [ :new, :lookup, :create, :destroy, :update_role, :resend_invite, :cancel_invite ]
    # The organization always keeps one active Admin (backend guard; the
    # Team actions modal hides these actions for that member too)
    before_action :protect_last_admin!, only: [ :destroy, :suspend ]
    before_action :require_admin_or_supervisor!, only: [ :suspend, :reactivate ]

    # === LIST TEAM MEMBERS ===
    def index
      @team_members = @partner.users
                        .includes(:roles, :identity_submissions)
                        .where.not(id: nil)
                        .order(created_at: :desc)

      @admins  = @team_members.select { |u| u.has_role?(:partner_admin) }
      @pending = @team_members.select { |u| u.invitation_accepted_at.nil? && u.invitation_sent_at.present? }
      # One list on the page: everyone not waiting on an invitation, admins first
      @members = (@team_members.to_a - @pending).sort_by { |u| [ u.has_role?(:partner_admin) ? 0 : 1, u.full_name.to_s.downcase ] }

      # Sectors with specialized roles get their own groups
      if onaca_sector?
        @surveyors   = @team_members.select { |u| u.has_role?(:partner_agent_surveyor) && !u.has_role?(:partner_admin) }
        @notaries    = @team_members.select { |u| u.has_role?(:partner_agent_notary) && !u.has_role?(:partner_admin) }
        @supervisors = @team_members.select { |u| u.has_role?(:partner_supervisor) && !u.has_role?(:partner_admin) }
        @agents = []
      elsif banking_sector?
        @bank_agents      = @team_members.select { |u| u.has_role?(:bank_agent) && !u.has_role?(:partner_admin) }
        @bank_tellers     = @team_members.select { |u| u.has_role?(:bank_teller) && !u.has_role?(:partner_admin) }
        @bank_supervisors = @team_members.select { |u| u.has_role?(:bank_supervisor) && !u.has_role?(:partner_admin) }
        @agents = []
      else
        @agents      = @team_members.select { |u| u.has_role?(:partner_agent) && !u.has_role?(:partner_admin) }
        @supervisors = @team_members.select { |u| u.has_role?(:partner_supervisor) && !u.has_role?(:partner_admin) }
      end
    end

    # === INVITE FORM ===
    # When linked from a verified BonID lookup card (?bonid=ABCDEF), skip the
    # redundant lookup step and jump straight to the confirm/role-assignment view.
    def new
      @role_options = role_options
      return unless params[:bonid].present?

      run_lookup
    end

    # === BONID LOOKUP (AJAX or form post) ===
    # Partner admin enters a BonID code → we return the person's name + masked email
    # so they can confirm before sending the invitation.
    # Free (it's the partner's own staff), but every lookup is in the
    # security log. When several BonIDs end with the code, ask for the birth
    # year like the dashboard does; never guess between people.
    def lookup
      @role_options = role_options
      run_lookup
    end

    # === SEND INVITATION ===
    def create
      if INVITE_HIDDEN_ROLES.include?(params[:role].to_s)
        flash[:error] = tt(:msg_role_invalid, role: params[:role])
        return redirect_to new_partner_portal_team_path
      end

      if (reason = cep_invite_invalid_reason)
        flash[:error] = reason
        return redirect_to new_partner_portal_team_path(bonid: params[:bonid])
      end

      result = TeamInvitationService.call(
        partner:     @partner,
        bonid:       params[:bonid],
        role:        params[:role],
        invited_by:  current_user,
        employee_id: params[:employee_id],
        office_code: resolved_office_code
      )

      if result.success?
        flash[:success] = tt(:msg_invited, name: result.user.full_name)
        redirect_to partner_portal_team_index_path
      else
        flash[:error] = result.error
        redirect_to new_partner_portal_team_path
      end
    end

    # === REVOKE ACCESS ===
    def destroy
      if @member == current_user
        flash[:error] = tt(:msg_remove_self)
        return redirect_to partner_portal_team_index_path
      end

      ActiveRecord::Base.transaction do
        # Remove all possible partner roles
        all_partner_role_keys.each { |r| @member.remove_role(r) if @member.has_role?(r) }
        @member.update!(partner_id: nil)
        @member.reset_staff_sessions!

        PartnerAuditLog.create!(
          partner:    @partner,
          event:      "team_member_revoked",
          details: {
            revoked_email: @member.email,
            revoked_name:  @member.full_name,
            revoked_by:    current_user.full_name,
            revoked_by_id: current_user.id,
            ip:            request.remote_ip
          }
        )

        TeamMailer.revoked(
          user:    @member,
          partner: @partner,
          role:    "partner_agent"
        ).deliver_later
      end

      flash[:success] = tt(:msg_removed, name: @member.full_name)
      redirect_to partner_portal_team_index_path
    end

    # === SUSPEND MEMBER ===
    def suspend
      if @member == current_user
        flash[:error] = tt(:msg_suspend_self)
        return redirect_to partner_portal_team_index_path
      end

      # Supervisors can only suspend agents/tellers, not admins
      if supervisor_only? && @member.has_role?(:partner_admin)
        flash[:error] = tt(:msg_suspend_admin)
        return redirect_to partner_portal_team_index_path
      end

      unless @member.active?
        flash[:warning] = tt(:msg_already_suspended, name: @member.full_name)
        return redirect_to partner_portal_team_index_path
      end

      ActiveRecord::Base.transaction do
        @member.update!(active: false)
        @member.reset_staff_sessions!

        PartnerAuditLog.create!(
          partner:    @partner,
          event:      "team_member_suspended",
          details: {
            suspended_email: @member.email,
            suspended_name:  @member.full_name,
            suspended_by:    current_user.full_name,
            suspended_by_id: current_user.id,
            reason:          params[:reason],
            ip:              request.remote_ip
          }
        )

        TeamMailer.suspended(
          user:    @member,
          partner: @partner,
          reason:  params[:reason]
        ).deliver_later
      end

      flash[:success] = tt(:msg_suspended, name: @member.full_name)
      redirect_to partner_portal_team_index_path
    end

    # === REACTIVATE MEMBER ===
    def reactivate
      if supervisor_only? && @member.has_role?(:partner_admin)
        flash[:error] = tt(:msg_reactivate_admin)
        return redirect_to partner_portal_team_index_path
      end

      if @member.active?
        flash[:warning] = tt(:msg_already_active, name: @member.full_name)
        return redirect_to partner_portal_team_index_path
      end

      ActiveRecord::Base.transaction do
        @member.update!(active: true)

        PartnerAuditLog.create!(
          partner:    @partner,
          event:      "team_member_reactivated",
          details: {
            reactivated_email: @member.email,
            reactivated_name:  @member.full_name,
            reactivated_by:    current_user.full_name,
            reactivated_by_id: current_user.id,
            ip:                request.remote_ip
          }
        )

        TeamMailer.reactivated(
          user:    @member,
          partner: @partner
        ).deliver_later
      end

      flash[:success] = tt(:msg_reactivated, name: @member.full_name)
      redirect_to partner_portal_team_index_path
    end

    # === PENDING INVITATIONS ===
    # New link (the old one stops working), sent again to the verified email
    def resend_invite
      return redirect_to(partner_portal_team_index_path, alert: tt(:msg_not_pending)) unless invitation_pending?(@member)

      TeamInvitationService.resend!(user: @member, partner: @partner, by: current_user)
      flash[:success] = tt(:msg_invite_resent, name: member_display_name(@member))
      redirect_to partner_portal_team_index_path
    end

    # Withdraw before it's accepted: roles and team link removed, link dead
    def cancel_invite
      return redirect_to(partner_portal_team_index_path, alert: tt(:msg_not_pending)) unless invitation_pending?(@member)

      TeamInvitationService.cancel!(user: @member, partner: @partner, by: current_user)
      flash[:success] = tt(:msg_invite_cancelled, name: member_display_name(@member))
      redirect_to partner_portal_team_index_path
    end

    # === REASSIGN ROLE ===
    def update_role
      if @member == current_user
        flash[:error] = tt(:msg_role_self)
        return redirect_to partner_portal_team_index_path
      end

      new_role = params[:role].to_s
      sector = partner_sector_key
      # Same list as the Invite modal (no hidden v1 roles, no admin for CEP)
      valid_keys = GovernmentRoleConstants.valid_role_keys_for(sector) & role_options.map(&:last)

      unless valid_keys.include?(new_role)
        flash[:error] = tt(:msg_role_invalid, role: new_role)
        return redirect_to partner_portal_team_index_path
      end

      old_roles = all_partner_role_keys.select { |r| @member.has_role?(r) }
      if old_roles == [ new_role ]
        flash[:warning] = tt(:msg_role_same, name: member_display_name(@member))
        return redirect_to partner_portal_team_index_path
      end
      if new_role != "partner_admin" && last_active_admin?(@member)
        flash[:error] = tt(:msg_last_admin)
        return redirect_to partner_portal_team_index_path
      end

      ActiveRecord::Base.transaction do
        # Remove all existing partner roles
        all_partner_role_keys.each { |r| @member.remove_role(r) if @member.has_role?(r) }

        # Assign new role
        @member.add_role(new_role)
        # Partner Portal (admin) and Agent portal (agents) are different
        # sign-ins: end open sessions so they sign in under the new role
        @member.reset_staff_sessions!

        new_label = GovernmentRoleConstants.role_label(sector, new_role)

        PartnerAuditLog.create!(
          partner:    @partner,
          event:      "team_member_role_changed",
          details: {
            member_email:  @member.email,
            member_name:   @member.full_name,
            old_roles:     old_roles,
            new_role:      new_role,
            new_role_label: new_label,
            changed_by:    current_user.full_name,
            ip:            request.remote_ip
          }
        )
      end

      flash[:success] = tt(:msg_role_changed, name: @member.full_name, role: GovernmentRoleConstants.translated_label(sector, new_role))
      redirect_to partner_portal_team_index_path
    end

    private

    # Shared by #new (?bonid= links) and #lookup (the form). Errors stay in
    # the invite step (shown in the modal), not as toasts.
    def run_lookup
      @bonid      = TeamInvitationService.clean_suffix(params[:bonid])
      @birth_year = params[:birth_year].to_s.strip.presence
      status, user = TeamInvitationService.resolve(@bonid, birth_year: @birth_year)
      audit_invite_lookup(status, user)

      case status
      when :multiple
        @needs_birth_year = true
        @lookup_error = @birth_year ? tt(:msg_multi_after_year) : tt(:msg_multi)
        return render :new, status: :unprocessable_entity
      when :not_found
        @needs_birth_year = @birth_year.present?
        @lookup_error = tt(:msg_no_bonid, bonid: @bonid)
        return render :new, status: :unprocessable_entity
      end

      @person = TeamInvitationService.profile(user)
      unless @person && @person[:verified]
        @lookup_error = tt(:msg_not_verified, name: user.full_name)
        return render :new, status: :unprocessable_entity
      end

      load_electoral_offices_for_cep
      render :confirm
    end

    def audit_invite_lookup(status, user)
      PartnerAuditLog.log!(@partner, current_user, "team_invite_lookup", {
        bonid_suffix:    @bonid.last(6),
        birth_year:      @birth_year.present?,
        result:          status.to_s,
        matched_user_id: user&.id,
        looked_up_by:    current_user.full_name,
        looked_up_by_id: current_user.id,
        ip:              request.remote_ip
      })
    rescue StandardError => e
      Rails.logger.error("[TeamController] invite lookup audit failed: #{e.class}: #{e.message}")
    end

    def tt(key, **opts)
      t("partner_portal.team_page.#{key}", **opts)
    end

    # Alias so controller + views can use current_user consistently
    def current_user
      current_portal_user
    end
    helper_method :current_user

    def set_partner_alias
      @partner = @current_partner
    end

    # PNH has their own officer invitation system — don't use this controller
    def redirect_law_enforcement
      sector = (@partner.department_sector || @partner.sector).to_s.downcase
      if %w[pnh law_enforcement].include?(sector)
        redirect_to partner_portal_law_enforcement_officers_path
      end
    end

    def set_member
      @member = @partner.users.find(params[:id])
    rescue ActiveRecord::RecordNotFound
      flash[:error] = tt(:msg_not_found)
      redirect_to partner_portal_team_index_path
    end

    def role_options
      sector = (@partner.department_sector || @partner.sector).to_s.downcase
      options = GovernmentRoleConstants.role_options_for(sector)

      # CEP v1: admin invites agents only. The admin seat is seeded;
      # we never hand out another admin via the invite flow. Hide
      # partner_admin from the CEP role picker. See 2026-04-20
      # scope reframe (verify + register voters only).
      options = options.reject { |(_, key)| key == "partner_admin" } if sector == "cep"
      # v1: supervisors have no portal yet (not an Agent-portal role, not an
      # admin), so an invited supervisor couldn't sign in anywhere. The roles
      # stay defined; they're just not offered until v1.1.
      options.reject { |(_, key)| INVITE_HIDDEN_ROLES.include?(key) }
    end

    # ============================================================
    # AUTHORIZATION
    # ============================================================
    def require_admin!
      return if current_user.has_role?(:partner_admin)

      flash[:error] = tt(:msg_only_admin)
      redirect_to partner_portal_team_index_path
    end

    def require_admin_or_supervisor!
      return if current_user.has_role?(:partner_admin)
      return if current_user.has_role?(:partner_supervisor)
      return if current_user.has_role?(:bank_supervisor)

      flash[:error] = tt(:msg_only_admin_or_supervisor)
      redirect_to partner_portal_team_index_path
    end

    # True when user is a supervisor but NOT an admin
    def supervisor_only?
      !current_user.has_role?(:partner_admin) &&
        (current_user.has_role?(:partner_supervisor) || current_user.has_role?(:bank_supervisor))
    end

    # ============================================================
    # SECTOR HELPERS
    # ============================================================
    def partner_sector_key
      (@partner.department_sector || @partner.sector).to_s.downcase
    end

    def onaca_sector?
      partner_sector_key == "onaca"
    end

    def banking_sector?
      GovernmentRoleConstants::BANKING_SECTORS.include?(partner_sector_key)
    end

    def cep_sector?
      partner_sector_key == "cep"
    end

    # CEP v1 assignments map cleanly onto the org chart:
    #   - partner_admin  = 1 of 9 CEP commissioners → CEP HQ (no biwo picker)
    #   - partner_agent  = field enrollment officer → must pick a BEK
    # BEDs are intentionally excluded — the BED-level institutional roles
    # (regional coordinators/supervisors) were dropped in the v1 role trim,
    # so no v1 invitee is ever assigned to a BED.
    def load_electoral_offices_for_cep
      return unless cep_sector?
      @beks = ElectoralOffice.bek.where(status: %w[open planned]).ordered
    end

    # Force the biwo to match the role:
    #   - partner_admin → always "CEP HQ — Port-au-Prince" (commissioner seat)
    #   - partner_agent → posted BEK id resolved to display_label
    # Other sectors pass their raw free-text office_code through unchanged.
    def resolved_office_code
      return params[:office_code].to_s.strip unless cep_sector?

      case params[:role].to_s
      when "partner_admin"
        "CEP HQ — Port-au-Prince"
      when "partner_agent"
        raw = params[:office_code].to_s.strip
        return nil if raw.blank?
        bek = ElectoralOffice.bek.find_by(id: raw)
        bek&.display_label
      end
    end

    # Reject CEP invites whose role/biwo combo is structurally invalid before
    # we hit the service. The service treats office_code as a free string, so
    # this is the only place that enforces the org chart.
    def cep_invite_invalid_reason
      return nil unless cep_sector?
      role = params[:role].to_s
      raw  = params[:office_code].to_s.strip

      case role
      when "partner_admin"
        # Admin seat is seeded, not invited. Block at the controller so a
        # crafted form post can't grant admin via the invite endpoint.
        tt(:msg_cep_no_admin)
      when "partner_agent"
        return tt(:msg_cep_choose_bek) if raw.blank?
        return tt(:msg_cep_bek_missing) unless ElectoralOffice.bek.exists?(id: raw)
        nil
      else
        tt(:msg_cep_role_invalid)
      end
    end

    ALL_PARTNER_ROLES = %i[
      partner_admin partner_agent partner_agent_surveyor partner_agent_notary partner_supervisor
      bank_agent bank_teller bank_supervisor
    ].freeze

    def all_partner_role_keys
      ALL_PARTNER_ROLES
    end

    def invitation_pending?(user) = user.invitation_sent_at.present? && user.invitation_accepted_at.nil?

    # Active, signed-up Admins (a pending invitee can't sign in yet)
    def active_admin_ids
      @active_admin_ids ||= @partner.users.with_role(:partner_admin).where(active: true)
                                    .where("users.invitation_sent_at IS NULL OR users.invitation_accepted_at IS NOT NULL")
                                    .pluck(:id)
    end

    def last_active_admin?(member)
      member.has_role?(:partner_admin) && active_admin_ids.include?(member.id) && active_admin_ids.size <= 1
    end
    helper_method :last_active_admin?

    def protect_last_admin!
      # Acting on yourself, or a supervisor on an Admin: those checks answer first
      return if @member == current_user || supervisor_only?
      return unless last_active_admin?(@member)

      flash[:error] = tt(:msg_last_admin)
      redirect_to partner_portal_team_index_path
    end

    def member_display_name(user) = helpers.team_member_name(user)

    # Change role in the Team actions modal: the Invite modal's list
    helper_method :role_options

    helper_method :onaca_sector?, :banking_sector?, :cep_sector?
  end
end
