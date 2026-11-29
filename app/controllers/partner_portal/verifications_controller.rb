# frozen_string_literal: true

module PartnerPortal
  # Verifications: the partner's one history of identity checks, Portal and
  # API (VerificationHistory). The old BonTouris token "show" was broken (no
  # templates, wrong route param) and is gone.
  class VerificationsController < PartnerPortal::BaseController
    before_action :require_verified_partner!

    def index
      # Second tab: citizens who granted this partner access (moved here from
      # the API page; citizen-level governance belongs with the history)
      @tab = params[:tab] == "consents" ? "consents" : "checks"
      if @tab == "consents" && request.format.html?
        @consent_grants = @current_partner.consent_grants
                                          .includes(citizen: :identity_submissions)
                                          .order(created_at: :desc)
                                          .page(params[:page]).per(25)
        @active_consents = @current_partner.consent_grants.where(status: :approved)
                                           .where("expires_at > ?", Time.current).count
        return render :consents
      end

      @history = VerificationHistory.new(
        @current_partner,
        channel: params[:channel], outcome: params[:outcome],
        from: params[:from], to: params[:to], page: params[:page]
      )

      respond_to do |format|
        format.html
        format.csv { stream_csv }
      end
    end

    private

    # Every row matching the filters, streamed (no page limit). A bulk
    # download of citizen data, so it is written to the partner audit log.
    def stream_csv
      csv = VerificationHistoryCsv.new(@history)
      PartnerAuditLog.log!(@current_partner, current_portal_user, "verifications_exported", {
        staff_id: current_portal_user&.id,
        staff_name: current_portal_user&.full_name,
        filters: { channel: @history.channel, outcome: @history.outcome,
                   from: @history.from&.iso8601, to: @history.to&.iso8601 },
        rows: @history.total_count,
        ip_address: request.remote_ip,
        exported_at: Time.current.iso8601
      })

      response.headers["Content-Type"] = "text/csv; charset=utf-8"
      response.headers["Content-Disposition"] = ActionDispatch::Http::ContentDisposition.format(disposition: "attachment", filename: csv.filename)
      response.headers["Cache-Control"] = "no-store"
      response.headers["X-Accel-Buffering"] = "no"
      response.headers.delete("Content-Length")
      self.response_body = Enumerator.new { |out| csv.each_line { |line| out << line } }
    end

    def require_verified_partner!
      return if @current_partner&.verified_at?

      redirect_to partner_portal_dashboard_path,
                  alert: "Your organization is not verified to perform scans."
    end
  end
end
