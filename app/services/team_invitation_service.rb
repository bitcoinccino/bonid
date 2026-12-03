# frozen_string_literal: true

# TeamInvitationService
# =====================
# Unified team invitation flow for ALL partner sectors except PNH/law enforcement.
#
# Universal rule: every invitee MUST have a verified BonID.
# Lookup by last 6 chars of BonID (no dashes) — name + email pulled from verified record.
#
# Roles come from GovernmentRoleConstants — sector-specific.
# Base: partner_admin, partner_agent, partner_supervisor
# ONACA: partner_admin, partner_agent_surveyor, partner_agent_notary, partner_supervisor
#
# Usage:
#   result = TeamInvitationService.call(
#     partner:     partner,
#     bonid:       "A3FB2C",              # last 6 chars, no dashes
#     role:        "partner_agent",       # role key from GovernmentRoleConstants
#     invited_by:  current_user,
#     employee_id: "DGI-EMP-0042",        # optional, partner admin provides
#     office_code: "Bureau Central PAP"   # optional, partner admin provides
#   )

class TeamInvitationService
  Result = Struct.new(:success?, :user, :error, keyword_init: true)

  def self.call(**args)
    new(**args).call
  end

  def initialize(partner:, bonid:, role:, invited_by:, employee_id: nil, office_code: nil)
    @partner     = partner
    @bonid       = bonid.to_s.strip.delete("-").upcase
    @role        = role.to_s
    @invited_by  = invited_by
    @employee_id = employee_id.to_s.strip.presence
    @office_code = office_code.to_s.strip.presence
  end

  def call
    return failure(tt(:err_bonid_required)) if @bonid.blank?
    return failure(tt(:err_role_required)) if @role.blank?

    # Validate role is valid for this partner's sector
    sector = partner_sector
    valid_keys = GovernmentRoleConstants.valid_role_keys_for(sector)
    unless valid_keys.include?(@role)
      return failure(tt(:msg_role_invalid, role: @role))
    end

    # ============================================================
    # LOOKUP: Find user by last 6 characters of BonID
    # ============================================================
    user = self.class.find_by_suffix(@bonid)

    return failure(tt(:err_no_suffix, bonid: @bonid)) unless user

    # ============================================================
    # GATE: Must have verified (approved) identity submission
    # ============================================================
    unless user.identity_submissions.approved.exists?
      return failure(tt(:err_not_verified, name: user.full_name))
    end

    # ============================================================
    # GATE: Already on this team with same role
    # ============================================================
    if user.partner_id == @partner.id && user.has_role?(@role)
      label = GovernmentRoleConstants.translated_label(sector, @role)
      return failure(tt(:err_already_member, name: user.full_name, role: label))
    end

    # ============================================================
    # GATE: Cannot invite yourself
    # ============================================================
    return failure(tt(:err_invite_self)) if user.id == @invited_by.id

    # ============================================================
    # ASSIGN: Role + partner association
    # ============================================================
    ActiveRecord::Base.transaction do
      user.add_role(@role) unless user.has_role?(@role)
      user.update!(partner_id: @partner.id) unless user.partner_id == @partner.id

      # Generate invitation token (Devise invitable)
      raw_token, digested_token = Devise.token_generator.generate(User, :invitation_token)
      user.update!(
        invitation_token:      digested_token,
        invitation_created_at: Time.current,
        invitation_sent_at:    Time.current,
        invited_by:            @invited_by
      )

      # Send invitation to the VERIFIED email only
      TeamMailer.invitation(
        user:    user,
        partner: @partner,
        role:    @role,
        token:   raw_token
      ).deliver_later

      # Audit trail
      PartnerAuditLog.create!(
        partner:    @partner,
        event:      "team_invitation_sent",
        details: {
          invited_by:    @invited_by.full_name,
          invited_by_id: @invited_by.id,
          invitee_email: user.email,
          invitee_name:  user.full_name,
          invitee_bonid: user.bonid,
          role:          @role,
          role_label:    GovernmentRoleConstants.role_label(sector, @role),
          employee_id:   @employee_id,
          office_code:   @office_code,
          sector:        sector,
          ip:            Current.request&.ip
        }
      )
    end

    Result.new(success?: true, user: user)
  rescue ActiveRecord::RecordInvalid => e
    failure(tt(:err_database, details: e.record.errors.full_messages.join(", ")))
  rescue => e
    Rails.logger.error "[TeamInvitationService] #{e.class}: #{e.message}"
    failure(tt(:err_generic))
  end

  # === LOOKUP (for the form preview) ===
  ALL_ROLE_KEYS = %w[partner_admin partner_agent partner_agent_surveyor partner_agent_notary partner_supervisor
                     bank_agent bank_teller bank_supervisor].freeze

  # An invitation link works for this long (checked on accept)
  INVITE_TTL = 7.days

  def self.expires_at(user) = user.invitation_sent_at && (user.invitation_sent_at + INVITE_TTL)

  def self.expired?(user) = user.invitation_sent_at.present? && user.invitation_sent_at < INVITE_TTL.ago

  # Pending invite: new link (the old one stops working), sent again to the
  # verified email, logged.
  def self.resend!(user:, partner:, by:)
    role = ALL_ROLE_KEYS.find { |r| user.has_role?(r) } || "partner_agent"
    raw_token, digested_token = Devise.token_generator.generate(User, :invitation_token)
    user.update!(invitation_token: digested_token, invitation_created_at: Time.current, invitation_sent_at: Time.current)
    TeamMailer.invitation(user: user, partner: partner, role: role, token: raw_token).deliver_later
    PartnerAuditLog.log!(partner, by, "team_invitation_resent", {
      invitee_name: user.full_name, invitee_email: user.email, role: role,
      resent_by: by&.full_name, resent_by_id: by&.id, ip: Current.request&.ip
    })
  end

  # Withdraw a pending invite: partner roles and team link removed, the link
  # no longer works, logged. Their BonID and citizen account are untouched.
  def self.cancel!(user:, partner:, by:)
    ActiveRecord::Base.transaction do
      roles = ALL_ROLE_KEYS.select { |r| user.has_role?(r) }
      roles.each { |r| user.remove_role(r) }
      user.update!(partner_id: nil, invitation_token: nil, invitation_sent_at: nil, invitation_created_at: nil)
      PartnerAuditLog.log!(partner, by, "team_invitation_cancelled", {
        invitee_name: user.full_name, invitee_email: user.email, roles: roles,
        cancelled_by: by&.full_name, cancelled_by_id: by&.id, ip: Current.request&.ip
      })
    end
  end

  def self.lookup(bonid_suffix)
    suffix = bonid_suffix.to_s.strip.delete("-").upcase
    return nil if suffix.blank?

    user = find_by_suffix(suffix)
    return nil unless user

    {
      bonid:     user.bonid,
      full_name: user.full_name,
      email:     mask_email(user.email),
      photo_url: (Rails.application.routes.url_helpers.url_for(user.photo) if user.photo.attached?),
      verified:  user.identity_submissions.approved.exists?
    }
  rescue
    nil
  end

  # Letters and digits only: no dashes, and no LIKE wildcards (% or _),
  # which used to match whoever came first.
  def self.clean_suffix(suffix)
    suffix.to_s.upcase.gsub(/[^A-Z0-9]/, "")
  end

  # Everyone whose BonID ends with these characters (6 or more, or the full
  # BonID). birth_year narrows it like the dashboard lookup: the year is part
  # of the BonID (DV-1989-M-…).
  def self.matches_for(suffix, birth_year: nil)
    cleaned = clean_suffix(suffix)
    return User.none if cleaned.length < 6

    scope = User.where("REPLACE(UPPER(bonid), '-', '') LIKE ?", "%#{cleaned}")
    year = birth_year.to_s.strip
    scope = scope.where("bonid LIKE ?", "%-#{year}-%") if year.match?(/\A(19|20)\d{2}\z/)
    scope
  end

  # [status, user]: :found (exactly one), :multiple (ask for the birth
  # year), or :not_found.
  def self.resolve(suffix, birth_year: nil)
    users = matches_for(suffix, birth_year: birth_year).limit(2).to_a
    return [ :not_found, nil ] if users.empty?
    return [ :multiple, nil ] if users.size > 1

    [ :found, users.first ]
  end

  # The one user whose BonID ends with these characters; nil when none, or
  # when several do (never guess between people).
  def self.find_by_suffix(suffix)
    status, user = resolve(suffix)
    status == :found ? user : nil
  end

  # Search by email OR BonID (unique identifiers — no fuzzy name matching).
  # Only returns CITIZENS with a verified BonID; excludes partner/system admins.
  # Returns up to `limit` matches.
  def self.search(query, limit: 12)
    q = query.to_s.strip
    return User.none if q.blank?

    suffix    = clean_suffix(q)
    return User.none if suffix.blank? && !q.include?("@")
    admin_ids = (User.with_role(:partner_admin).ids + User.with_role(:admin_user).ids).uniq

    User
      .where(id: IdentitySubmission.approved.select(:user_id)) # verified BonID only
      .where.not(id: admin_ids)                                # not a partner/system admin
      .where("email ILIKE :q OR REPLACE(UPPER(bonid), '-', '') LIKE :suffix",
             q: "%#{User.sanitize_sql_like(q)}%", suffix: "%#{suffix.presence || '-'}")
      .limit(limit)
  end

  # Profile hash used by the invite UI (photo, name, masked email, verified flag).
  def self.profile(user)
    return nil unless user
    {
      bonid:     user.bonid,
      full_name: user.full_name,
      email:     mask_email(user.email),
      photo_url: (Rails.application.routes.url_helpers.url_for(user.photo) if user.photo.attached?),
      verified:  user.identity_submissions.approved.exists?
    }
  rescue
    nil
  end

  def self.mask_email(email)
    return nil if email.blank?
    local, domain = email.split("@")
    return email if local.length <= 2
    "#{local[0..1]}#{'*' * [ local.length - 2, 4 ].min}@#{domain}"
  end

  private

  def tt(key, **opts)
    I18n.t("partner_portal.team_page.#{key}", **opts)
  end

  def failure(msg)
    Result.new(success?: false, error: msg)
  end

  def partner_sector
    (@partner.department_sector || @partner.sector).to_s.downcase
  end
end
