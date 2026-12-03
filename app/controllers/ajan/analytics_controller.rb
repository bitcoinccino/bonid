# frozen_string_literal: true

# Ajan::AnalyticsController
# =========================
# Agent-facing analytics for the partner they belong to. Scoped to lookup /
# scan activity the agent's partner has generated. Deliberately narrow —
# agents don't get the full partner-admin analytics surface (fiscal, payments,
# reconciliation) until those are explicitly asked for.
module Ajan
  class AnalyticsController < Ajan::ApplicationController
    def index
      @partner = current_partner

      scans       = @partner.qr_scans
      today_scans = scans.where("created_at >= ?", Time.current.beginning_of_day)

      @stats = {
        total_scans:   scans.count,
        scans_today:   today_scans.count,
        # Same rule as the "Mine" filter: agent-portal scans store agent_id
        # and staff_id, partner-dashboard scans staff_id only
        scans_mine:    scans.where("metadata->>'staff_id' = :me OR metadata->>'agent_id' = :me", me: current_agent.id.to_s).count,
        mismatches:    @partner.partner_audit_logs.where(event: "identity_mismatch").count
      }

      # Every one of the last 14 days, quiet days included (0), so the chart
      # shows the trend. Groupdate buckets by the local (Haiti) date, like
      # "Scans today" and the table times; a plain DATE(created_at) is the
      # UTC date and put evening scans on the next day.
      @scans_by_day = scans.group_by_day(:created_at, last: 14).count.to_a

      # Recent activity: scans plus failed attempts and mismatches from the
      # security log (they have no QrScan: see LookupAttemptLog). Filters:
      # all, QR, manual, or only this agent's.
      @mode = params[:mode].presence_in(%w[qr manual mine]) || "all"
      @recent_scans = recent_activity(scans, limit: 20)

      return unless current_sector == "cep"

      election = BonvoteElection.where(status: "active").order(created_at: :desc).first ||
                 BonvoteElection.order(created_at: :desc).first
      return unless election

      partner_enrollments = VoterEligibilityRecord
        .where(bonvote_election: election, registered_by_partner_id: @partner.id)

      @voter_stats = {
        election_title:   election.title,
        partner_enrolled: partner_enrollments.eligible.count,
        today_enrolled:   partner_enrollments.where("registered_at >= ?", Time.current.beginning_of_day).count
      }
    end

    private

    # One row of Recent scans. kind: :scan, :failed or :mismatch
    Row = Struct.new(:kind, :at, :bonid, :attempted, :citizen, :staff_id, :staff_name,
                     :manual, :photo_confirmed, :status, keyword_init: true)

    ATTEMPT_EVENTS = [ LookupAttemptLog::EVENT, "identity_mismatch" ].freeze

    def recent_activity(scans, limit:)
      me = current_agent.id.to_s

      scan_scope = scans.includes(identity_submission: :user).order(created_at: :desc)
      scan_scope = scan_scope.where(manual: true) if @mode == "manual"
      scan_scope = scan_scope.where(manual: [ false, nil ]) if @mode == "qr"
      scan_scope = scan_scope.where("metadata->>'staff_id' = :me OR metadata->>'agent_id' = :me", me: me) if @mode == "mine"

      rows = scan_scope.limit(limit).map do |scan|
        meta = scan.metadata || {}
        Row.new(kind: :scan, at: scan.created_at, bonid: scan.identity_submission&.bonid,
                citizen: scan.identity_submission&.user&.full_name,
                staff_id: (meta["staff_id"] || meta["agent_id"]).to_s, staff_name: meta["staff_name"],
                manual: scan.manual?, photo_confirmed: meta["confirmed_at"].present?)
      end

      logs = @partner.partner_audit_logs.where(event: ATTEMPT_EVENTS).order(created_at: :desc)
      logs = logs.where("metadata->>'staff_id' = :me OR metadata->>'agent_id' = :me", me: me) if @mode == "mine"
      # A mismatch is always a typed lookup; a failed attempt says how it came in
      logs = logs.where("event = 'identity_mismatch' OR metadata->>'via' = 'manual'") if @mode == "manual"
      logs = logs.where(event: LookupAttemptLog::EVENT).where("metadata->>'via' = 'qr'") if @mode == "qr"

      rows += logs.limit(limit).map do |log|
        meta = log.metadata || {}
        mismatch = log.event == "identity_mismatch"
        Row.new(kind: (mismatch ? :mismatch : :failed), at: log.created_at,
                bonid: meta["bonid"], attempted: meta["attempted"], citizen: (meta["citizen_name"] if mismatch),
                staff_id: (meta["staff_id"] || meta["agent_id"]).to_s, staff_name: meta["staff_name"] || meta["agent_name"],
                manual: mismatch || meta["via"] == "manual", status: meta["status"])
      end

      rows.sort_by(&:at).reverse.first(limit)
    end
  end
end
