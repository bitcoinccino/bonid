# frozen_string_literal: true

# API health for the partner's developer console, from the COMPLETE request
# log (partner_api_logs, one row per request) rather than the 1-in-25 sample
# in api_access_logs. Aggregated in PostgreSQL.
class ApiHealth
  def initialize(partner)
    @partner = partner
  end

  def calls_24h  = counts[:calls_24h]
  def calls_7d   = counts[:calls_7d]
  def errors_24h = counts[:errors_24h]
  def errors_7d  = counts[:errors_7d]

  def error_rate_7d
    calls_7d.zero? ? nil : (errors_7d * 100.0 / calls_7d).round(1)
  end

  # Typical (median) and slowest-5% response times over 7 days, in ms
  def p50_ms = counts[:p50]
  def p95_ms = counts[:p95]

  def last_call_at  = counts[:last_call_at]
  def ever_succeeded? = counts[:ever_succeeded]

  # Same 7-day window as the error rate above it, so old errors never sit
  # next to "0.0% error rate"
  def recent_errors(limit: 5)
    @recent_errors ||= scope.where("status_code >= 400")
                            .where("COALESCE(requested_at, created_at) >= ?", 7.days.ago)
                            .order(Arel.sql("COALESCE(requested_at, created_at) DESC"))
                            .limit(limit)
                            .pluck(:status_code, :request_method, :endpoint, Arel.sql("COALESCE(requested_at, created_at)"))
                            .map { |code, verb, path, at| { status: code, method: verb, path: redact(path), at: at } }
  end

  private

  def scope = PartnerApiLog.where(partner_id: @partner.id)

  def counts
    @counts ||= begin
      row = ActiveRecord::Base.connection.select_one(ActiveRecord::Base.sanitize_sql_array([ <<~SQL, pid: @partner.id, d1: 24.hours.ago, d7: 7.days.ago ]))
        SELECT COUNT(*) FILTER (WHERE t >= :d1)                          AS calls_24h,
               COUNT(*) FILTER (WHERE t >= :d7)                          AS calls_7d,
               COUNT(*) FILTER (WHERE t >= :d1 AND status_code >= 400)   AS errors_24h,
               COUNT(*) FILTER (WHERE t >= :d7 AND status_code >= 400)   AS errors_7d,
               percentile_cont(0.5)  WITHIN GROUP (ORDER BY response_time_ms) FILTER (WHERE t >= :d7) AS p50,
               percentile_cont(0.95) WITHIN GROUP (ORDER BY response_time_ms) FILTER (WHERE t >= :d7) AS p95,
               MAX(t)                                                    AS last_call_at,
               BOOL_OR(status_code BETWEEN 200 AND 299)                  AS ever_succeeded
          FROM (SELECT COALESCE(requested_at, created_at) AS t, status_code, response_time_ms
                  FROM partner_api_logs WHERE partner_id = :pid) l
      SQL
      {
        calls_24h: row["calls_24h"].to_i, calls_7d: row["calls_7d"].to_i,
        errors_24h: row["errors_24h"].to_i, errors_7d: row["errors_7d"].to_i,
        p50: row["p50"]&.to_f&.round, p95: row["p95"]&.to_f&.round,
        last_call_at: row["last_call_at"] && Time.zone.parse(row["last_call_at"].to_s),
        ever_succeeded: ActiveModel::Type::Boolean.new.cast(row["ever_succeeded"]) || false
      }
    end
  end

  # BonIDs in paths shown with only their last 6, like everywhere else
  def redact(path)
    path.to_s.gsub(%r{/([A-Z]{2}-\d{4}-[A-Z]-[A-Z]+-[A-Z0-9-]+)}i) { "/#{ApplicationController.helpers.mask_bonid(::Regexp.last_match(1))}" }
  end
end
