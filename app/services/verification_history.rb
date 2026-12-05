# frozen_string_literal: true

# One history of every identity check a partner made, Portal and API, for
# the partner portal's Verifications page. Built as a single UNION ALL in
# PostgreSQL (filtered, sorted and paginated there, never in Ruby):
#
#   Scanned (QR) / Manual + Confirm    qr_scans            -> verified / confirmed
#   Manual + Not a Match                partner_audit_logs  -> mismatch
#   API                                 partner_api_logs    -> verified (2xx) / failed
#
# Every row has: occurred_at, channel (portal|api), method (qr|typed|api),
# outcome (verified|confirmed|mismatch|failed), bonid, citizen_name,
# staff_name (nil for API), credits (nil when not recorded).
class VerificationHistory
  PER_PAGE = 25
  CHANNELS = %w[portal api].freeze
  OUTCOME_GROUPS = {
    "success" => %w[verified confirmed],
    "failure" => %w[mismatch failed]
  }.freeze

  Row = Struct.new(:row_key, :occurred_at, :channel, :method, :outcome, :bonid,
                   :citizen_name, :staff_name, :credits, keyword_init: true) do
    def success? = %w[verified confirmed].include?(outcome)
  end

  attr_reader :page, :channel, :outcome, :from, :to

  def initialize(partner, channel: nil, outcome: nil, from: nil, to: nil, page: 1)
    @partner = partner
    @channel = channel.presence_in(CHANNELS)
    @outcome = outcome.presence_in(OUTCOME_GROUPS.keys)
    @from    = parse_date(from)
    @to      = parse_date(to)
    @page    = [ page.to_i, 1 ].max
  end

  def rows
    @rows ||= fetch(limit: PER_PAGE, offset: (page - 1) * PER_PAGE)
  end

  # Every row matching the filters, newest first, in batches (CSV export)
  EXPORT_BATCH = 1000

  def each_row
    return enum_for(:each_row) unless block_given?

    offset = 0
    loop do
      batch = fetch(limit: EXPORT_BATCH, offset: offset)
      batch.each { |row| yield row }
      break if batch.size < EXPORT_BATCH

      offset += EXPORT_BATCH
    end
  end

  # Counting never looks at the ledger: only the visible page needs costs
  def total_count
    @total_count ||= connection.select_value("SELECT COUNT(*) FROM (#{union_sql}) h #{where_sql}").to_i
  end

  # The filtered, unpaginated union without ledger lookups (VerificationAnalytics
  # aggregates over it)
  def filtered_sql = "SELECT * FROM (#{union_sql}) h #{where_sql}"

  def total_pages = [ (total_count.to_f / PER_PAGE).ceil, 1 ].max
  def next_page   = page < total_pages ? page + 1 : nil
  def prev_page   = page > 1 ? page - 1 : nil

  private

  def connection = ActiveRecord::Base.connection

  def select_all(sql) = connection.select_all(sql).to_a

  # Filter, sort and paginate the cheap union first; then, for only the rows
  # on this page, fall back to the credit ledger for costs not saved on the
  # row itself (scans and API calls from before costs were recorded).
  def fetch(limit:, offset:)
    select_all(page_sql(limit: limit, offset: offset)).map do |r|
      Row.new(**r.symbolize_keys.slice(*Row.members).merge(
        occurred_at: cast_time(r["occurred_at"]),
        credits: r["credits"] && BigDecimal(r["credits"].to_s)
      ))
    end
  end

  def page_sql(limit:, offset:)
    sanitize(<<~SQL, portal_key: CreditLedgerEntry::PORTAL_LOOKUP_ENDPOINT, pid: @partner.id)
      SELECT p.*, COALESCE(p.saved_credits, led.amount) AS credits
        FROM (
          SELECT * FROM (#{union_sql}) h #{where_sql}
           ORDER BY occurred_at DESC, row_key DESC
           LIMIT #{limit.to_i} OFFSET #{offset.to_i}
        ) p
        LEFT JOIN LATERAL (
          SELECT ABS(c.amount) AS amount
            FROM credit_ledger_entries c
           WHERE p.saved_credits IS NULL
             AND p.ledger_kind IS NOT NULL
             AND c.partner_id = :pid
             AND UPPER(c.bonid) = UPPER(p.bonid)
             AND c.created_at BETWEEN p.occurred_at - INTERVAL '1 minute' AND p.occurred_at + INTERVAL '1 minute'
             AND ((p.ledger_kind = 'portal' AND c.endpoint_key = :portal_key AND c.entry_type IN ('deduction', 'free_lookup'))
               OR (p.ledger_kind = 'api' AND c.endpoint_key LIKE 'Api::%' AND c.entry_type = 'deduction'))
           ORDER BY ABS(EXTRACT(EPOCH FROM (c.created_at - p.occurred_at)))
           LIMIT 1
        ) led ON true
       ORDER BY p.occurred_at DESC, p.row_key DESC
    SQL
  end

  def union_sql
    parts = []
    parts << portal_scans_sql << portal_mismatches_sql unless channel == "api"
    parts << api_sql unless channel == "portal"
    parts.join("\nUNION ALL\n")
  end

  def portal_scans_sql
    sanitize(<<~SQL, pid: @partner.id)
      SELECT 'scan-' || qs.id                              AS row_key,
             COALESCE(qs.scanned_at, qs.created_at)       AS occurred_at,
             'portal'                                      AS channel,
             CASE WHEN qs.metadata->>'suffix_lookup' = 'true' OR qs.manual THEN 'typed' ELSE 'qr' END AS method,
             CASE WHEN qs.metadata->>'suffix_lookup' = 'true' THEN 'confirmed' ELSE 'verified' END    AS outcome,
             s.bonid                                       AS bonid,
             NULLIF(TRIM(CONCAT_WS(' ', u.first_name, u.last_name)), '') AS citizen_name,
             COALESCE(qs.metadata->>'staff_name',
                      CASE WHEN qs.officer_id IS NOT NULL THEN NULLIF(qs.verified_by, 'Officer') END) AS staff_name,
             NULLIF(qs.metadata->>'staff_id', '')::bigint  AS staff_id,
             NULLIF(qs.metadata->>'credits', '')::numeric  AS saved_credits,
             'portal'                                      AS ledger_kind
        FROM qr_scans qs
        LEFT JOIN identity_submissions s ON s.id = qs.identity_submission_id
        LEFT JOIN users u ON u.id = s.user_id
       WHERE qs.partner_id = :pid
    SQL
  end

  def portal_mismatches_sql
    sanitize(<<~SQL, pid: @partner.id)
      SELECT 'mismatch-' || pal.id                         AS row_key,
             pal.created_at                                AS occurred_at,
             'portal'                                      AS channel,
             'typed'                                       AS method,
             'mismatch'                                    AS outcome,
             pal.metadata->>'bonid'                        AS bonid,
             pal.metadata->>'citizen_name'                 AS citizen_name,
             COALESCE(pal.metadata->>'staff_name', pal.metadata->>'agent_name') AS staff_name,
             NULLIF(COALESCE(pal.metadata->>'staff_id', pal.metadata->>'agent_id'), '')::bigint AS staff_id,
             0::numeric                                    AS saved_credits,
             NULL                                          AS ledger_kind
        FROM partner_audit_logs pal
       WHERE pal.partner_id = :pid AND pal.event = 'identity_mismatch'
    SQL
  end

  # Older rows (before bonid was stored) still show for identity endpoints,
  # with the BonID read from the path.
  def api_sql
    sanitize(<<~SQL, pid: @partner.id)
      SELECT 'api-' || l.id                                AS row_key,
             COALESCE(l.requested_at, l.created_at)       AS occurred_at,
             'api'                                         AS channel,
             'api'                                         AS method,
             CASE WHEN l.status_code BETWEEN 200 AND 299 THEN 'verified' ELSE 'failed' END AS outcome,
             b.bonid                                       AS bonid,
             NULLIF(TRIM(CONCAT_WS(' ', u.first_name, u.last_name)), '') AS citizen_name,
             NULL                                          AS staff_name,
             NULL::bigint                                  AS staff_id,
             CASE WHEN l.credits_charged IS NOT NULL THEN l.credits_charged
                  WHEN l.status_code NOT BETWEEN 200 AND 299 THEN 0  -- failed calls are never charged
             END                                           AS saved_credits,
             'api'                                         AS ledger_kind
        FROM partner_api_logs l
        CROSS JOIN LATERAL (
          SELECT UPPER(COALESCE(l.bonid, substring(l.endpoint FROM '^/api/v1/identity/([^/?]+)'))) AS bonid
        ) b
        LEFT JOIN users u ON u.bonid = b.bonid
       WHERE l.partner_id = :pid AND b.bonid IS NOT NULL
    SQL
  end

  def where_sql
    conds = []
    conds << sanitize("outcome IN (:o)", o: OUTCOME_GROUPS[outcome]) if outcome
    conds << sanitize("occurred_at >= :f", f: from.beginning_of_day) if from
    conds << sanitize("occurred_at <= :t", t: to.end_of_day) if to
    conds.any? ? "WHERE #{conds.join(' AND ')}" : ""
  end

  def sanitize(sql, **binds) = ActiveRecord::Base.sanitize_sql_array([ sql, binds ])

  def parse_date(value)
    Date.iso8601(value.to_s) if value.present?
  rescue Date::Error
    nil
  end

  def cast_time(value)
    value.is_a?(String) ? Time.zone.parse(value) : value&.in_time_zone
  end
end
