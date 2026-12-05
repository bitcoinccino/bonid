# frozen_string_literal: true

require "csv"

# CSV of the partner's consent register (Verifications → Consents): same rows,
# filters, labels and masking as the page. Streamed line by line.
class ConsentRegisterCsv
  FORMULA_START = /\A[=+\-@\t\r]/

  def initialize(register, locale: I18n.locale)
    @register = register
    @locale = locale
  end

  def filename = "bonid-consents-#{Time.zone.today.iso8601}.csv"

  def each_line
    return enum_for(:each_line) unless block_given?

    I18n.with_locale(@locale) do
      yield CSV.generate_line(header)
      @register.each_grant { |grant| yield CSV.generate_line(line(grant).map { |v| safe(v) }) }
    end
  end

  private

  def t(key, **o) = I18n.t("partner_portal.verifications.#{key}", **o)

  def header
    [ t(:col_citizen), "BonID", t(:col_scopes), t(:csv_scope_codes), t(:col_status), t(:col_granted), t(:col_expires),
      t(:csv_ended_at), t(:csv_ended_by), t(:csv_last_accessed), t(:csv_api_calls) ]
  end

  def line(grant)
    citizen = grant.citizen
    bonid = citizen&.identity_submissions&.select(&:status_approved?)&.last&.bonid || citizen&.bonid
    scopes = helpers.visible_consent_scopes(grant.granted_scopes.presence || grant.requested_scopes)
    state = ConsentRegister.state(grant)
    [
      citizen&.full_name,
      bonid.present? ? helpers.mask_bonid(bonid) : nil,
      scopes.map { |s| helpers.partner_scope_label(s) }.join(", "),
      scopes.join(" "),
      t("consent_#{state}"),
      (grant.granted_at || grant.created_at)&.to_date&.iso8601,
      grant.expires_at&.to_date&.iso8601,
      ended_at(grant, state)&.to_date&.iso8601,
      ended_by(grant, state),
      grant.last_accessed_at&.in_time_zone&.iso8601,
      grant.access_count.to_i
    ]
  end

  def ended_at(grant, state) = state == "revoked" ? grant.revoked_at : (grant.expires_at if state == "expired")

  def ended_by(grant, state)
    return t(:ended_by_expiry) if state == "expired"
    return nil unless state == "revoked"

    case ConsentRegister.revoked_by(grant)
    when :citizen then t(:by_citizen)
    when :partner then grant.metadata["revoked_by_name"].presence || t(:by_your_team)
    end
  end

  def safe(value)
    value.is_a?(String) && value.match?(FORMULA_START) ? "'#{value}" : value
  end

  def helpers = ApplicationController.helpers
end
