# frozen_string_literal: true

# Partner Analytics (every sector): identity-check KPIs over a period, from
# the same data as the Verifications history (VerificationHistory) plus the
# complete API log (partner_api_logs, every request) and the credit ledger.
# Every number is aggregated in PostgreSQL.
class VerificationAnalytics
  PERIODS = [ 7, 30, 90 ].freeze
  DEFAULT_DAYS = 30
  METHODS = %w[qr typed api].freeze

  attr_reader :days, :start_date, :end_date

  def initialize(partner, days: nil)
    @partner = partner
    @days = PERIODS.include?(days.to_i) ? days.to_i : DEFAULT_DAYS
    @end_date = Time.zone.today
    @start_date = @end_date - (@days - 1)
    @history = VerificationHistory.new(partner, from: @start_date.iso8601, to: @end_date.iso8601)
  end

  # { "qr" => { Date => count }, "typed" => {...}, "api" => {...} }, every day filled
  def daily_by_method
    @daily_by_method ||= begin
      counts = select_all(<<~SQL)
        SELECT DATE(occurred_at AT TIME ZONE 'UTC' AT TIME ZONE #{quote(tz)}) AS day, method, COUNT(*) AS n
          FROM (#{@history.filtered_sql}) f
         GROUP BY 1, 2
      SQL
      dates = (start_date..end_date).to_a
      METHODS.index_with do |m|
        dates.index_with { |d| counts.find { |r| r["method"] == m && r["day"].to_date == d }&.dig("n").to_i }
      end
    end
  end

  def outcomes
    @outcomes ||= select_all("SELECT outcome, COUNT(*) AS n FROM (#{@history.filtered_sql}) f GROUP BY 1")
                  .to_h { |r| [ r["outcome"], r["n"].to_i ] }
                  .then { |h| %w[verified confirmed mismatch failed].index_with { |o| h[o].to_i } }
  end

  def total_checks = outcomes.values.sum
  def successful_checks = outcomes["verified"] + outcomes["confirmed"]

  # Share of typed lookups the staff answered "Not a Match"
  def mismatch_rate
    decided = outcomes["confirmed"] + outcomes["mismatch"]
    decided.zero? ? nil : (outcomes["mismatch"] * 100.0 / decided).round(1)
  end

  # Top staff by successful portal checks, with their mismatches. Named by
  # the person's current name (it was saved as a copy on each scan, the
  # email when they had no name yet); scans from before staff were recorded
  # are one "not recorded" row (staff_name nil), so the list adds up to the
  # portal checks.
  def staff_leaderboard(limit: 8)
    @staff_leaderboard ||= select_all(<<~SQL).map { |r| r.transform_values { |v| v.is_a?(String) && v.match?(/\A\d+\z/) ? v.to_i : v } }
      SELECT COALESCE(NULLIF(TRIM(CONCAT_WS(' ', su.first_name, su.last_name)), ''), MAX(f.staff_name), su.email) AS staff_name,
             COUNT(*) FILTER (WHERE f.outcome IN ('verified', 'confirmed')) AS checks,
             COUNT(*) FILTER (WHERE f.outcome = 'mismatch')                 AS mismatches
        FROM (#{@history.filtered_sql}) f
        LEFT JOIN users su ON su.id = f.staff_id
       WHERE f.channel = 'portal'
       GROUP BY COALESCE(f.staff_id::text, f.staff_name), su.first_name, su.last_name, su.email
       ORDER BY (COALESCE(f.staff_id::text, f.staff_name) IS NULL), checks DESC, mismatches DESC, 1
       LIMIT #{limit.to_i}
    SQL
  end

  # Paid spend vs. free daily portal lookups, from the credit ledger
  def credits
    @credits ||= begin
      r = select_all(sanitize(<<~SQL, pid: @partner.id, from: window_start, to: window_end, portal: CreditLedgerEntry::PORTAL_LOOKUP_ENDPOINT)).first || {}
        SELECT COALESCE(SUM(ABS(amount)) FILTER (WHERE entry_type = 'deduction' AND endpoint_key = :portal), 0)    AS portal_spent,
               COALESCE(SUM(ABS(amount)) FILTER (WHERE entry_type = 'deduction' AND endpoint_key LIKE 'Api::%'), 0) AS api_spent,
               COUNT(*) FILTER (WHERE entry_type = 'deduction' AND endpoint_key = :portal)                           AS paid_lookups,
               COUNT(*) FILTER (WHERE entry_type = 'free_lookup')                                                    AS free_lookups
          FROM credit_ledger_entries
         WHERE partner_id = :pid AND created_at BETWEEN :from AND :to
      SQL
      {
        portal_spent: BigDecimal(r["portal_spent"].to_s.presence || "0"),
        api_spent: BigDecimal(r["api_spent"].to_s.presence || "0"),
        paid_lookups: r["paid_lookups"].to_i,
        free_lookups: r["free_lookups"].to_i
      }.tap { |h| h[:total_spent] = h[:portal_spent] + h[:api_spent] }
    end
  end

  # Every API request (complete log, not the 1-in-25 sample)
  def api
    @api ||= begin
      r = select_all(sanitize(<<~SQL, pid: @partner.id, from: window_start, to: window_end)).first || {}
        SELECT COUNT(*)                                   AS total,
               COUNT(*) FILTER (WHERE status_code >= 400) AS errors,
               ROUND(AVG(response_time_ms)::numeric, 0)   AS avg_ms
          FROM partner_api_logs
         WHERE partner_id = :pid AND COALESCE(requested_at, created_at) BETWEEN :from AND :to
      SQL
      total = r["total"].to_i
      errors = r["errors"].to_i
      { total: total, errors: errors,
        error_rate: total.zero? ? nil : (errors * 100.0 / total).round(1),
        avg_ms: r["avg_ms"]&.to_i }
    end
  end

  def as_json(*)
    { days: days, start_date: start_date, end_date: end_date, outcomes: outcomes,
      mismatch_rate: mismatch_rate, daily_by_method: daily_by_method,
      staff: staff_leaderboard, credits: credits, api: api }
  end

  private

  def window_start = start_date.in_time_zone.beginning_of_day
  def window_end   = end_date.in_time_zone.end_of_day
  def tz = Time.zone.tzinfo.name
  def connection = ActiveRecord::Base.connection
  def quote(v) = connection.quote(v)
  def select_all(sql) = connection.select_all(sql).to_a
  def sanitize(sql, **binds) = ActiveRecord::Base.sanitize_sql_array([ sql, binds ])
end
