# app/controllers/api/v1/citizen/consent_grants_controller.rb
module Api
  module V1
    module Citizen
      # Citizen-only. A partner holds grant_token (request_consent, OAuth
      # redirect), so the token alone must never be enough: the request has
      # to come from the signed-in citizen who owns the grant, as a POST with
      # a CSRF token (no skip) — never a GET link.
      class ConsentGrantsController < ApplicationController
        before_action :authenticate_citizen!

        def approve_consent
          @grant = current_citizen.consent_grants.find_by(grant_token: params[:grant_token].to_s)

          if @grant.nil?
            respond_to do |format|
              format.html { render :approve_consent, status: :not_found }
              format.json { render json: { error: "Invalid or missing grant token" }, status: :not_found }
            end
            return
          end

          if @grant.expired?
            @grant.update!(status: :expired)
            respond_to do |format|
              format.html { render :approve_consent, status: :gone }
              format.json { render json: { error: "This consent link has expired." }, status: :gone }
            end
            return
          end

          case params[:decision]
          when "approve"
            @grant.grant!(scopes: @grant.requested_scopes)
            System::OauthNotifier.consent_approved(@grant).deliver_later
            ConsentWebhookJob.perform_later(@grant.id, "consent.approved") rescue nil
          when "reject"
            reject_grant!
          else
            respond_to do |format|
              format.html { render plain: "Invalid decision parameter", status: :bad_request }
              format.json { render json: { error: "Invalid decision parameter" }, status: :bad_request }
            end
            return
          end

          # ✅ Dual output for both browser clicks and API requests
          respond_to do |format|
            format.html { render :approve_consent }
            format.json do
              render json: {
                message: "Consent #{params[:decision] == "approve" ? "approved" : "rejected"} successfully",
                status: @grant.status,
                partner: @grant.partner.name
              }, status: :ok
            end
          end
        end

        private

        # revoke! (not a bare status update): cancels the partner's tokens for
        # this citizen, writes the audit trail and queues ONE consent.revoked
        # webhook. There's no "request for more" case here: a citizen has at
        # most one grant per partner (unique index on citizen_id+partner_id).
        def reject_grant!
          @grant.revoke!(reason: "Citizen rejected consent")
          System::OauthNotifier.consent_revoked(@grant).deliver_later
        end
      end
    end
  end
end
