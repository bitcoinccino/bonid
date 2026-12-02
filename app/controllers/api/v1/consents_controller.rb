# frozen_string_literal: true

module Api
  module V1
    class ConsentsController < ActionController::API
      # Stateless controller — no Devise or portal auth
      protect_from_forgery with: :null_session if respond_to?(:protect_from_forgery)

      # ======================================================
      # POST /api/v1/request_consent  (Partner-triggered)
      # ======================================================
      def create
        partner = find_partner_by_api_key(extract_partner_key)
        return render json: { error: "Unauthorized partner" }, status: :unauthorized unless partner

        citizen = User.find_by(bonid: params[:bonid])
        return render json: { error: "Citizen not found" }, status: :not_found unless citizen

        scopes = Array(params[:scopes]).map(&:to_s)
        return render json: { error: "Missing scopes" }, status: :unprocessable_entity if scopes.empty?

        grant = ConsentGrant.create!(
          citizen: citizen,
          partner: partner,
          requested_scopes: scopes,
          requested_at: Time.current,
          metadata: {
            ip: request.remote_ip,
            ua: request.user_agent
          }
        )

        Citizens::ConsentMailer.with(grant: grant).request_notification.deliver_later

        # Nothing about the citizen beyond what the partner sent (the BonID):
        # their name etc. is only shared once they approve.
        render json: {
          message: "Consent request created successfully",
          grant_id: grant.id,
          grant_token: grant.grant_token,
          status: grant.status,
          bonid: citizen.bonid,
          partner: partner.slice(:id, :name, :sector),
          scopes: scopes
        }, status: :ok
      rescue => e
        Rails.logger.error("[Consent#create] #{e.class}: #{e.message}")
        render json: { error: "Internal error: #{e.message}" }, status: :internal_server_error
      end

      private

      # Extract API key from header (Partner)
      def extract_partner_key
        request.headers["X-Partner-Api-Key"].presence
      end

      # SHA256 fast path + BCrypt fallback (matches base_controller pattern)
      def find_partner_by_api_key(api_key)
        return nil if api_key.blank?

        sha_digest = Digest::SHA256.hexdigest(api_key)
        partner = ::Partner.find_by(api_key_digest: sha_digest)

        if partner.nil?
          partner = ::Partner.where.not(api_key_digest: nil).detect do |p|
            digest = p.api_key_digest.to_s
            next false if digest.blank?
            next false unless digest.start_with?("$2")

            begin
              BCrypt::Password.new(digest).is_password?(api_key)
            rescue BCrypt::Errors::InvalidHash
              false
            end
          end
        end

        partner
      end
    end
  end
end
