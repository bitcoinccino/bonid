# frozen_string_literal: true

# Unified presenter wrapping any citizen-facing activity event (QR scan,
# consent, transaction, application) for the citizen Aktivite page.
#
# Titles are written as action-narrative sentences — e.g. "Ou retire aksè
# Zellus", "Ou di wi a Zellus pou 5,000 HTG" — so the feed reads like a
# natural audit diary, not a status table. All copy lives under
# citizen_portal.activity_event.* and renders in the current I18n.locale
# (the citizen's portal language).
#
# Each source model stays untouched. The controller hands in the record
# via one of the `from_*` factories; the view only touches the presenter
# interface (#kind, #icon, #title, #subtitle, #timestamp, #status,
# #status_color, #deep_link).
class CitizenActivityEvent
  include ActionView::Helpers::NumberHelper

  KINDS = %i[scan consent transaction application session oath device].freeze

  # Category groupings used by the Phase 3 filter pills.
  # - security       → things that touched your identity (who scanned, who logged in)
  # - financial      → money movements
  # - administrative → permissions granted/revoked, applications, signed oaths
  CATEGORY_BY_KIND = {
    scan:         :security,
    session:      :security,
    device:       :security,
    transaction:  :financial,
    consent:      :administrative,
    application:  :administrative,
    oath:         :administrative,
    update:       :administrative
  }.freeze

  attr_reader :kind, :source_record, :timestamp

  def initialize(kind:, source_record:, timestamp:, icon:, title:, subtitle: nil,
                 status: nil, status_color: nil, deep_link: nil, event_data: nil, org_logo: nil,
                 org_name: nil, title_key: nil, location: nil, deep_link_label: nil, title_opts: {})
    @kind          = kind
    @source_record = source_record
    @timestamp     = timestamp
    @icon          = icon
    @title         = title
    @subtitle      = subtitle
    @status        = status
    @status_color  = status_color
    @deep_link     = deep_link
    @event_data    = event_data
    @org_logo      = org_logo
    @org_name      = org_name
    @title_key     = title_key
    @location      = location
    @deep_link_label = deep_link_label
    @title_opts    = title_opts || {}
  end

  # One-word call to action for the deep link ("Gérer", "Voir"), only on
  # entries the citizen can act on; nil hides the link.
  def deep_link_label
    @deep_link_label && self.class.tr("cta.#{@deep_link_label}")
  end

  # Display version of the title: partner name bold, action regular, place
  # lighter ("**Zèllus** a consulté votre BonID · Pembroke Pines, FL").
  # Events without those parts fall back to the plain title.
  def title_html
    h = ActionController::Base.helpers
    return h.content_tag(:span, title) unless @org_name && @title_key

    marker = "\u0000"
    before, after = self.class.tr(@title_key, org: marker, **@title_opts).split(marker, 2)
    parts = [ before.to_s, h.content_tag(:strong, @org_name, class: "activity-org-name"), after.to_s ]
    parts << h.content_tag(:span, " · #{@location}", class: "activity-loc") if @location.present?
    h.safe_join(parts)
  end

  # The acting partner's logo (an attached ActiveStorage file), shown next to
  # its name; nil when the partner has none.
  def org_logo; @org_logo; end

  def icon;        @icon;        end
  def title;       @title.presence || self.class.tr("fallback_title"); end
  def subtitle;    @subtitle;    end
  def status;      @status;      end
  def status_color; @status_color; end
  def deep_link;   @deep_link;   end

  def category
    CATEGORY_BY_KIND[@kind]
  end

  # ------------------------------------------------------------
  # Notification bell (Citizens::AlertCounter)
  # ------------------------------------------------------------
  # Only things other people (or the system) did ring the bell. The
  # citizen's own actions — granting or removing access, answering a
  # transaction, sending an application, signing the election oath —
  # stay in the Activité feed but are never "unread".
  def notifiable?
    case @kind
    when :scan        then true
    when :device      then true
    when :consent     then %w[pending expired].include?(consent_status) && !%w[granted revoked].include?(consent_action)
    when :transaction then %w[pending expired].include?(@source_record.status.to_s)
    when :application then %w[under_review approved rejected].include?(@source_record.status.to_s)
    else false
    end
  end

  # Stable id for NotificationRead. Consent and application keys include
  # the step, so a later change (e.g. access expiring) is a new notification.
  def notification_key
    id = @source_record.id
    case @kind
    when :scan        then "scan:#{id}"
    when :device      then "device:#{id}"
    when :consent     then "consent:#{id}:#{@timestamp.to_i}"
    when :transaction then "txn:#{id}"
    when :application then "app:#{id}:#{@source_record.status}"
    end
  end

  def consent_status
    (@event_data && @event_data[:status]).presence || @source_record.status.to_s
  end

  def consent_action
    @event_data && @event_data[:action].to_s
  end

  # ------------------------------------------------------------
  # Detail rows for the expandable panel on each activity row.
  # Returns an array of [label, value] pairs. Blank values are dropped.
  # ------------------------------------------------------------
  def details
    rows = case @kind
    when :scan        then scan_detail_rows
    when :consent     then consent_detail_rows
    when :transaction then transaction_detail_rows
    when :application then application_detail_rows
    when :session     then session_detail_rows
    when :oath        then oath_detail_rows
    else                   []
    end
    rows.reject { |(_, v)| v.blank? }
  end

  # Shorthand for this presenter's translation namespace.
  def self.tr(key, **opts)
    I18n.t("citizen_portal.activity_event.#{key}", **opts)
  end

  def tr(key, **opts)
    self.class.tr(key, **opts)
  end

  # Localized month abbreviation (1-based month).
  def self.month_abbr(month)
    tr("months")[month - 1]
  end

  # Full absolute timestamp for the detail panel — e.g. "30 Mas 2026 a 14:32".
  def full_timestamp
    format_full_time(@timestamp)
  end

  private

  def format_full_time(t)
    return nil if t.blank?
    t = t.in_time_zone
    tr("full_time", day: t.day, month: self.class.month_abbr(t.month), year: t.year, time: t.strftime("%H:%M"))
  end

  def scan_detail_rows
    log = @source_record
    qr  = log.qr_scan
    [
      [ tr("rows.partner"),    self.class.scan_org_name(log) ],
      [ tr("rows.sector"),     log.partner&.sector&.humanize ],
      [ tr("rows.method"),     qr&.manual ? tr("rows.method_manual") : tr("rows.method_qr") ],
      [ tr("rows.commune"),    qr&.city.presence || log.city.presence ],
      [ tr("rows.department"), qr&.department&.name.presence || log.region.presence ],
      [ tr("rows.country"),    log.country.presence ],
      [ tr("rows.exact_date"), format_full_time(log.scanned_at || log.created_at) ]
    ]
  end

  def consent_detail_rows
    cg       = @source_record
    ev       = @event_data || {}
    details  = ev[:details] || {}
    ev_scope = Array(details["scopes"]).compact.join(", ").presence
    ev_reas  = details["reason"].to_s.presence
    [
      [ tr("rows.partner"),             cg.partner&.name ],
      [ tr("rows.action"),              ev[:action_label] ],
      [ tr("rows.access_at_time"),      ev_scope ],
      [ tr("rows.reason"),              ev_reas ],
      [ tr("rows.current_status"),      cg.status&.humanize ],
      [ tr("rows.access_requested"),    Array(cg.requested_scopes).compact.join(", ").presence ],
      [ tr("rows.access_granted"),      Array(cg.granted_scopes).compact.join(", ").presence ],
      [ tr("rows.first_consent"),       format_full_time(cg.created_at) ],
      [ tr("rows.last_granted"),        format_full_time(cg.granted_at) ],
      [ tr("rows.last_revoked"),        format_full_time(cg.revoked_at) ],
      [ tr("rows.expires"),             format_full_time(cg.expires_at) ],
      [ tr("rows.last_partner_access"), format_full_time(cg.last_accessed_at) ],
      [ tr("rows.access_count"),        cg.access_count.to_i.positive? ? cg.access_count.to_s : nil ]
    ]
  end

  def transaction_detail_rows
    tc = @source_record
    [
      [ tr("rows.partner"),     tc.partner&.name ],
      [ tr("rows.status"),      tc.status&.humanize ],
      [ tr("rows.amount"),      self.class.format_amount(tc) ],
      [ tr("rows.type"),        tc.transaction_type&.humanize ],
      [ tr("rows.description"), tc.description.presence ],
      [ tr("rows.reference"),   tc.reference_id.presence ],
      [ tr("rows.created"),     format_full_time(tc.created_at) ],
      [ tr("rows.decided"),     format_full_time(tc.decided_at) ],
      [ tr("rows.expires"),     format_full_time(tc.expires_at) ]
    ]
  end

  def application_detail_rows
    sa = @source_record
    [
      [ tr("rows.partner"),           sa.partner&.name ],
      [ tr("rows.form"),              sa.partner_schema&.name ],
      [ tr("rows.status"),            sa.status&.humanize ],
      [ tr("rows.verification_code"), sa.verification_code.presence ],
      [ tr("rows.paid"),              sa.paid ? tr("rows.yes") : tr("rows.no") ],
      [ tr("rows.submitted"),         format_full_time(sa.submitted_at) ],
      [ tr("rows.reviewed"),          format_full_time(sa.reviewed_at) ],
      [ tr("rows.last_update"),       format_full_time(sa.updated_at) ],
      [ tr("rows.rejection_reason"),  sa.rejection_reason.presence ]
    ]
  end

  def session_detail_rows
    cs = @source_record
    ua = cs.user_agent.to_s
    [
      [ tr("rows.device"),     cs.device_type.to_s.capitalize.presence ],
      [ tr("rows.browser"),    ua.present? ? ua.truncate(90) : nil ],
      [ tr("rows.ip_address"), cs.ip_address.presence ],
      [ tr("rows.city"),       cs.city.presence ],
      [ tr("rows.country"),    cs.country.presence ],
      [ tr("rows.source"),     humanized_login_source(cs.login_source) ],
      [ tr("rows.exact_date"), format_full_time(cs.created_at) ]
    ]
  end

  def oath_detail_rows
    oak = @source_record
    [
      [ tr("rows.election"),     oak.bonvote_election&.title.presence || tr("rows.election_number", id: oak.bonvote_election_id) ],
      [ tr("rows.oath_version"), oak.oath_version ],
      [ tr("rows.signed"),       format_full_time(oak.accepted_at) ],
      [ tr("rows.ip_address"),   oak.ip_address.presence ],
      [ tr("rows.fingerprint"),  oak.digest&.first(24) ],
      [ tr("rows.kyc"),          oak.identity_submission_id ? tr("rows.kyc_signature", id: oak.identity_submission_id) : nil ]
    ]
  end

  def humanized_login_source(src)
    return nil if src.blank?
    return tr("rows.partner_source", name: src.sub("partner:", "").titleize) if src.start_with?("partner:")
    src.humanize
  end

  public

  # Relative time label shown on each row.
  # Same-day  → "Jodi a a 10:45"
  # Yesterday → "Yè a 14:20"
  # ≤ 6 days  → "N jou de sa"
  # older     → "15 Me" (same year) or "15 Me 2024"
  def timestamp_label
    t     = timestamp.in_time_zone
    today = Time.current.in_time_zone.to_date
    date  = t.to_date
    days  = (today - date).to_i

    case days
    when 0        then tr("time.today_at", time: t.strftime("%H:%M"))
    when 1        then tr("time.yesterday_at", time: t.strftime("%H:%M"))
    when 2..6     then tr("time.days_ago", count: days)
    else               date_for_bucket(date)
    end
  end

  # Date bucket used for grouping — a Symbol for today/yesterday,
  # a Date otherwise. Equal buckets share a divider row.
  def date_bucket
    return :empty if timestamp.nil?
    date  = timestamp.in_time_zone.to_date
    today = Time.current.in_time_zone.to_date
    days  = (today - date).to_i
    return :today     if days == 0
    return :yesterday if days == 1
    date
  end

  # Divider label for a bucket returned by #date_bucket.
  def self.date_bucket_label(bucket)
    case bucket
    when :today     then tr("time.today")
    when :yesterday then tr("time.yesterday")
    when Date       then new_date_bucket_label(bucket)
    else                 ""
    end
  end

  def self.new_date_bucket_label(date)
    today = Time.current.in_time_zone.to_date
    month = month_abbr(date.month)
    if date.year == today.year
      tr("time.day_month", day: date.day, month: month)
    else
      tr("time.day_month_year", day: date.day, month: month, year: date.year)
    end
  end

  private

  def date_for_bucket(date)
    self.class.new_date_bucket_label(date)
  end

  public

  # ------------------------------------------------------------
  # Factories — one per source
  # ------------------------------------------------------------

  # The organisation that made a scan / lookup, as the citizen should see
  # it: the partner (on the log, the scan, or the officer's agency). Never
  # log.organization — that's the internet provider of the scanner's IP from
  # geolocation (e.g. "Comcast Cable Communications"). nil if unknown.
  def self.scan_org_name(log)
    scan_org(log).try(:name).presence
  end

  # The partner behind a scan / lookup (log, scan, or the officer's agency)
  def self.scan_org(log)
    [
      log.try(:partner),
      log.try(:qr_scan).try(:partner),
      log.try(:officer).try(:partner),
      log.try(:qr_scan).try(:officer).try(:partner)
    ].find { |p| p.try(:name).present? }
  end

  # One notification line: **who** + action (+ " · " grey suffix: place or
  # amount, omitted when there is none). Returns the plain title and the
  # parts title_html needs, to splat into new().
  def self.line(key, bold, suffix = nil, **opts)
    plain = tr("line.#{key}", org: bold, **opts)
    plain = "#{plain} · #{suffix}" if suffix.present?
    { title: plain, org_name: bold, title_key: "line.#{key}", location: suffix.presence, title_opts: opts }
  end

  US_STATES = {
    "Alabama" => "AL", "Alaska" => "AK", "Arizona" => "AZ", "Arkansas" => "AR", "California" => "CA",
    "Colorado" => "CO", "Connecticut" => "CT", "Delaware" => "DE", "Florida" => "FL", "Georgia" => "GA",
    "Hawaii" => "HI", "Idaho" => "ID", "Illinois" => "IL", "Indiana" => "IN", "Iowa" => "IA",
    "Kansas" => "KS", "Kentucky" => "KY", "Louisiana" => "LA", "Maine" => "ME", "Maryland" => "MD",
    "Massachusetts" => "MA", "Michigan" => "MI", "Minnesota" => "MN", "Mississippi" => "MS", "Missouri" => "MO",
    "Montana" => "MT", "Nebraska" => "NE", "Nevada" => "NV", "New Hampshire" => "NH", "New Jersey" => "NJ",
    "New Mexico" => "NM", "New York" => "NY", "North Carolina" => "NC", "North Dakota" => "ND", "Ohio" => "OH",
    "Oklahoma" => "OK", "Oregon" => "OR", "Pennsylvania" => "PA", "Rhode Island" => "RI", "South Carolina" => "SC",
    "South Dakota" => "SD", "Tennessee" => "TN", "Texas" => "TX", "Utah" => "UT", "Vermont" => "VT",
    "Virginia" => "VA", "Washington" => "WA", "West Virginia" => "WV", "Wisconsin" => "WI", "Wyoming" => "WY",
    "District of Columbia" => "DC", "Puerto Rico" => "PR"
  }.freeze

  # "Pòtoprens, Ouest" in Haiti; abroad the region, US states as their
  # code ("Pembroke Pines, FL"). nil when unknown.
  def self.scan_location(log, qr_scan = log.try(:qr_scan))
    commune = qr_scan.try(:city).presence || log.try(:city).presence
    area    = qr_scan.try(:department).try(:name).presence || log.try(:region).presence
    area    = US_STATES.fetch(area, area) if log.try(:country).to_s.upcase == "US" && area
    area    = nil if area == commune
    [ commune, area ].compact.join(", ").presence
  end

  def self.org_logo_for(partner)
    logo = partner.try(:logo)
    logo if logo.respond_to?(:attached?) && logo.attached?
  end

  def self.from_qr_scan(log)
    # The partner's own name, never the scanner's internet provider
    org        = scan_org_name(log) || tr("a_partner_capitalized")
    qr_scan    = log.qr_scan
    commune    = qr_scan&.city.presence || log.city.presence
    location   = scan_location(log, qr_scan)

    # Plain wording: "scanned your QR" vs "looked up your BonID number".
    title = qr_scan&.manual ? tr("scan.looked_up", org: org) : tr("scan.scanned", org: org)
    title = tr("scan.with_location", title: title, location: location) if location

    new(
      kind:          :scan,
      source_record: log,
      timestamp:     log.scanned_at || log.created_at,
      icon:          qr_scan&.manual ? "ri-search-line" : "ri-qr-scan-2-line",
      title:         title,
      subtitle:      nil,
      status:        nil,
      status_color:  nil,
      deep_link:     nil,
      org_logo:      org_logo_for(scan_org(log)),
      org_name:      scan_org_name(log) || tr("a_partner_capitalized"),
      title_key:     (qr_scan&.manual ? "scan.looked_up" : "scan.scanned"),
      location:      location
    )
  end

  # Returns one CitizenActivityEvent per entry in the ConsentGrant's audit_log
  # (granted, revoked, expired, status_change, …) so the citizen feed reads as a
  # full history. Falls back to a single derived event when audit_log is blank.
  def self.events_from_consent_grant(cg)
    partner_name = cg.partner&.name.presence || tr("a_partner")
    audit        = cg.audit_log.is_a?(Hash) ? cg.audit_log : {}

    return [ build_consent_event_from_state(cg, partner_name) ] if audit.blank?

    entries = audit.filter_map { |ts_key, payload|
      ts = parse_audit_timestamp(ts_key)
      next nil if ts.nil?
      [ ts, payload || {} ]
    }.sort_by(&:first)

    entries = collapse_status_change_dupes(entries)

    events = entries.filter_map { |ts, payload| build_consent_event_from_audit(cg, partner_name, ts, payload) }
    events.presence || [ build_consent_event_from_state(cg, partner_name) ]
  end

  def self.parse_audit_timestamp(key)
    Time.iso8601(key.to_s)
  rescue ArgumentError, TypeError
    nil
  end

  # grant!/revoke! call update! (which fires after_update_commit → status_change)
  # and then explicit append_audit!("granted"/"revoked") at the same wall-clock
  # second. Drop the status_change rows when an explicit action exists at the
  # same second so the feed doesn't double up.
  def self.collapse_status_change_dupes(entries)
    entries.group_by { |ts, _| ts.to_i }.flat_map { |_, group|
      explicit = group.find { |_, p| %w[granted revoked].include?(p["action"].to_s) }
      explicit ? [ explicit ] : group
    }.sort_by(&:first)
  end

  def self.build_consent_event_from_audit(cg, partner_name, ts, payload)
    action = payload["action"].to_s
    return nil if action == "soft_delete" # admin-only action; not citizen-facing

    details = payload["details"] || {}
    status  = payload["status"].to_s.presence || cg.status.to_s

    title, subtitle, action_label =
      case action
      when "granted"
        scopes = Array(details["scopes"]).compact
        sub    = scope_summary(scopes)
        [ line(:consent_granted, partner_name), sub, tr("consent.action_granted") ]
      when "revoked"
        reason = details["reason"].to_s
        sub    = (reason.present? && reason != "Citizen revoked from dashboard" && reason != "Citizen denied consent") ? reason : nil
        [ line(:consent_revoked, partner_name), sub, tr("consent.action_revoked") ]
      when "status_change"
        [ line(:consent_changed, partner_name), nil, tr("consent.action_status_change") ]
      else
        [ line(:consent_changed, partner_name), nil, action.humanize.presence ]
      end

    new(
      kind:          :consent,
      source_record: cg,
      timestamp:     ts,
      icon:          consent_icon_for(status),
      **title,
      subtitle:      subtitle,
      status:        nil,
      status_color:  consent_color_for(status),
      deep_link:     Rails.application.routes.url_helpers.citizens_consents_path,
      deep_link_label: "manage",
      event_data:    { action: action, action_label: action_label, status: status, details: details }
    )
  end

  def self.build_consent_event_from_state(cg, partner_name)
    scopes = Array(cg.granted_scopes.presence || cg.requested_scopes)
    title = case cg.status
    when "approved" then line(:consent_granted, partner_name)
    when "revoked"  then line(:consent_revoked, partner_name)
    when "pending"  then line(:consent_pending, partner_name)
    when "expired"  then line(:consent_expired, partner_name)
    else                 line(:consent_changed, partner_name)
    end
    subtitle = scope_summary(scopes)

    new(
      kind:          :consent,
      source_record: cg,
      timestamp:     cg.created_at,
      icon:          consent_icon_for(cg.status),
      **title,
      subtitle:      subtitle,
      status:        nil,
      status_color:  cg.status_theme[:css],
      deep_link:     Rails.application.routes.url_helpers.citizens_consents_path,
      deep_link_label: "manage",
      event_data:    nil
    )
  end

  def self.consent_color_for(status)
    case status
    when "approved" then "success"
    when "pending"  then "warning"
    when "revoked"  then "danger"
    else                 "secondary"
    end
  end

  def self.from_transaction_consent(tc)
    partner_name = tc.partner&.name.presence || tr("a_partner")
    amount_str   = format_amount(tc)
    type_label   = tc.transaction_type&.humanize&.downcase

    # Partner first, the amount as the grey suffix (every state, expired too)
    title = case tc.status
    when "approved" then line(:txn_approved, partner_name, amount_str)
    when "denied"   then line(:txn_denied,   partner_name, amount_str)
    when "pending"  then line(:txn_pending,  partner_name, amount_str)
    when "expired"  then line(:txn_expired,  partner_name, amount_str)
    else                 line(:txn_changed,  partner_name, amount_str)
    end

    # Subtitle: only add type if the title is amount-based (avoid redundancy)
    subtitle = if amount_str && type_label
                 type_label.capitalize
    end

    new(
      kind:          :transaction,
      source_record: tc,
      timestamp:     tc.created_at,
      icon:          transaction_icon_for(tc.status),
      **title,
      subtitle:      subtitle,
      status:        nil,
      status_color:  transaction_status_color(tc.status),
      deep_link:     Rails.application.routes.url_helpers.citizens_transaction_consents_path,
      deep_link_label: "view"
    )
  end

  def self.from_service_application(sa)
    partner_name = sa.partner&.name.presence || tr("a_partner")
    form_name    = sa.partner_schema&.name.presence

    title = case sa.status
    when "draft"
              { title: (form_name ? tr("application.draft_for", form: form_name) : tr("application.draft")) }
    when "submitted"    then line(:app_submitted, partner_name)
    when "under_review" then line(:app_under_review, partner_name)
    when "approved"     then line(:app_approved, partner_name)
    when "rejected"     then line(:app_rejected, partner_name)
    when "cancelled"    then line(:app_cancelled, partner_name)
    else                     line(:app_updated, partner_name)
    end

    subtitle = [ form_name, sa.verification_code ].compact.uniq.reject { |s| title[:title].include?(s.to_s) }.join(" · ").presence

    new(
      kind:          :application,
      source_record: sa,
      timestamp:     sa.updated_at,
      icon:          "ri-file-list-3-line",
      **title,
      subtitle:      subtitle,
      status:        nil,
      status_color:  application_status_color(sa.status),
      deep_link:     nil
    )
  end

  # Session / login event. Accepts an optional `new_device` keyword so the
  # caller (controller) can precompute the "first time from this IP" flag in
  # one batch query instead of re-hitting the DB per row.
  def self.from_session(cs, new_device: nil)
    new_device = cs.new_device? if new_device.nil?
    device     = cs.device_type.to_s.capitalize.presence
    location   = device_location(cs.city, cs.country)
    source     = humanize_login_source(cs.login_source)

    title =
      if new_device
        line(:new_device, device || tr("line.a_device"), location)
      elsif device
        line(:signed_in_on, tr("line.you"), location, device: device)
      else
        line(:signed_in, tr("line.you"), location)
      end
    subtitle = source

    new(
      kind:          :session,
      source_record: cs,
      timestamp:     cs.created_at,
      icon:          new_device ? "ri-alert-line" : "ri-login-circle-line",
      **title,
      subtitle:      subtitle,
      status:        nil,
      status_color:  new_device ? "warning" : "secondary",
      deep_link:     nil
    )
  end

  # New-browser sign-in (KnownDevice), the same event that sends the
  # "new device" email (Citizens::DeviceRecognition). Bell-only — the
  # Activité feed already shows logins via CitizenSession.
  def self.from_known_device(kd)
    new(
      kind:          :device,
      source_record: kd,
      timestamp:     kd.created_at,
      icon:          "ri-alert-line",
      **line(:new_device, device_label(kd), device_location(kd.city, kd.country)),
      subtitle:      nil,
      status:        nil,
      status_color:  "warning",
      deep_link:     Rails.application.routes.url_helpers.citizens_settings_path(anchor: "settings-devices-panel"),
      deep_link_label: "manage"
    )
  end

  # Signed-oath event — one per (citizen, election, oath_version).
  # Deep-linked to the oath page itself so citizens can re-read the
  # text they agreed to even after signing.
  def self.from_oath_acknowledgement(oak)
    election_label = oak.bonvote_election&.title.presence ||
                     tr("oath.election_year", year: oak.bonvote_election&.election_date&.year)
    new(
      kind:          :oath,
      source_record: oak,
      timestamp:     oak.accepted_at,
      icon:          "ri-quill-pen-line",
      **line(:oath, tr("line.oath_label"), nil, election: election_label),
      subtitle:      tr("oath.subtitle", version: oak.oath_version),
      status:        nil,
      status_color:  "success",
      deep_link:     nil
    )
  end

  # ------------------------------------------------------------
  # Helpers
  # ------------------------------------------------------------

  # "Chrome sur Windows" (KnownDevice#label is English: "Chrome on Windows")
  def self.device_label(kd)
    kd.label.to_s.sub(" on ", " #{tr("line.device_on")} ").presence || tr("line.a_device")
  end

  # Sign-in place: the city, plus the country when it isn't Haiti
  # (only city and country are stored for sessions and devices).
  def self.device_location(city, country)
    code = country.to_s.upcase
    [ city.presence, (code.presence unless code == "HT") ].compact.join(", ").presence
  end

  # Renewal / name change history for Activité: sent, then updated or
  # refused. Plain lines, no partner, no place, no link.
  def self.events_from_identity_update(sub)
    kind = tr(sub.reason.to_s == "name_change" ? "line.kind_name_change" : "line.kind_renewal")
    build = lambda do |label_key, ts, icon, color|
      new(kind: :update, source_record: sub, timestamp: ts, icon: icon,
          **line(:update, tr("line.#{label_key}"), nil, kind: kind),
          status_color: color, deep_link: nil)
    end

    events = [ build.call(:update_sent, sub.created_at, "ri-refresh-line", "secondary") ]
    if sub.status_approved?
      events << build.call(:update_done, sub.verified_at || sub.updated_at, "ri-shield-check-line", "success")
    elsif sub.status_rejected?
      events << build.call(:update_refused, sub.updated_at, "ri-close-circle-line", "danger")
    end
    events
  end

  def self.humanize_login_source(src)
    return nil if src.blank?
    return tr("session.via", name: src.sub("partner:", "").titleize) if src.start_with?("partner:")
    nil # "citizen_portal" is the default — don't add noise
  end

  def self.format_amount(tc)
    return nil unless tc.amount.present? && tc.amount.to_f > 0
    currency = tc.currency.presence || "HTG"
    formatted = ActiveSupport::NumberHelper.number_to_delimited(tc.amount.to_f, delimiter: ",", separator: ".")
    # Trim trailing ".0" for whole numbers
    formatted = formatted.sub(/\.0+$/, "")
    "#{formatted} #{currency}"
  end

  # Plain names for what a partner can see (shown under access events),
  # keyed by scope under citizen_portal.activity_event.scopes.
  def self.scope_label(scope)
    key = scope.to_s.tr(":", "_")
    I18n.t("citizen_portal.activity_event.scopes.#{key}", default: scope.to_s.tr(":_", "  "))
  end

  def self.scope_summary(scopes)
    labels = Array(scopes).map(&:to_s).reject { |sc| sc == "openid" }.map { |sc| scope_label(sc) }
    return nil if labels.empty?
    tr("scope_summary", list: "#{labels.first(3).join(', ')}#{labels.size > 3 ? '…' : ''}")
  end

  def self.transaction_icon_for(status)
    case status
    when "approved" then "ri-checkbox-circle-line"
    when "denied"   then "ri-close-circle-line"
    when "pending"  then "ri-hourglass-line"
    when "expired"  then "ri-time-line"
    else                 "ri-exchange-funds-line"
    end
  end

  def self.consent_icon_for(status)
    case status
    when "approved" then "ri-lock-unlock-line"
    when "revoked"  then "ri-lock-line"
    when "pending"  then "ri-hourglass-line"
    when "expired"  then "ri-calendar-close-line"
    else                 "ri-id-card-line"
    end
  end

  def self.transaction_status_color(status)
    case status
    when "approved" then "success"
    when "denied"   then "danger"
    when "expired"  then "secondary"
    else                 "warning"
    end
  end

  def self.application_status_color(status)
    case status
    when "approved"     then "success"
    when "rejected"     then "danger"
    when "cancelled"    then "secondary"
    when "under_review" then "info"
    when "submitted"    then "primary"
    else                     "warning" # draft
    end
  end
end
