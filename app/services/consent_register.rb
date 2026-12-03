# frozen_string_literal: true

# The partner's consent register (Verifications → Consents): every citizen
# who granted, or once granted, this partner access. One query for the page
# and the CSV, so both show the same rows for the same filters.
#
#   status: all | active | revoked | expired   (pending only appears in all)
#   q:      citizen name, or the last characters of their BonID (697C56)
class ConsentRegister
  STATUSES = %w[all active revoked expired].freeze

  attr_reader :partner, :status, :query

  def initialize(partner, status: nil, q: nil, page: nil)
    @partner = partner
    @status = status.presence_in(STATUSES) || "all"
    @query = q.to_s.strip.first(80)
    @page = page
  end

  def grants
    @grants ||= filtered.includes(:revoked_by, citizen: :identity_submissions)
                        .order(created_at: :desc).page(@page).per(25)
  end

  # Every matching row, for the CSV (no page limit)
  def each_grant(&)
    filtered.includes(:revoked_by, citizen: :identity_submissions).order(created_at: :desc).find_each(&)
  end

  def total_count = grants.total_count

  # Counts for the filter pills, within the current search
  def counts
    @counts ||= begin
      scope = searched
      { "all" => scope.count, "active" => by_status(scope, "active").count,
        "revoked" => by_status(scope, "revoked").count, "expired" => by_status(scope, "expired").count }
    end
  end

  def filtered = by_status(searched, status)

  # Ended (revoked or past its expiry) vs still running, as shown on the page
  def self.state(grant)
    case grant.status.to_s
    when "pending" then "pending"
    when "revoked" then "revoked"
    when "expired" then "expired"
    else grant.expires_at.present? && grant.expires_at > Time.current ? "active" : "expired"
    end
  end

  # :citizen, :partner (with the staff member) or nil for older rows
  def self.revoked_by(grant)
    return nil unless grant.status.to_s == "revoked"

    role = grant.metadata.is_a?(Hash) ? grant.metadata["revoked_by"] : nil
    return role.to_sym if role.present?
    return :citizen if grant.revoked_by_id.present? && grant.revoked_by_id == grant.citizen_id
    return :citizen if grant.change_reason.to_s.start_with?("Citizen")

    nil
  end

  private

  def base = partner.consent_grants

  def searched
    return base if query.blank?

    like = "%#{ActiveRecord::Base.sanitize_sql_like(query)}%"
    code = query.upcase.gsub(/[^A-Z0-9]/, "")
    scope = base.joins(:citizen)
    name_match = "CONCAT_WS(' ', users.first_name, users.middle_name, users.last_name) ILIKE :like"
    if code.length >= 4
      scope.where("#{name_match} OR REPLACE(users.bonid, '-', '') ILIKE :code", like: like,
                  code: "%#{ActiveRecord::Base.sanitize_sql_like(code)}")
    else
      scope.where(name_match, like: like)
    end
  end

  def by_status(scope, state)
    now = Time.current
    case state
    when "active"  then scope.where(status: :approved).where("consent_grants.expires_at > ?", now)
    when "revoked" then scope.where(status: :revoked)
    when "expired"
      scope.where(status: :expired)
           .or(scope.where(status: :approved).where("consent_grants.expires_at IS NULL OR consent_grants.expires_at <= ?", now))
    else scope
    end
  end
end
