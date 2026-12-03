# frozen_string_literal: true

# Ajan::SessionsController
# =========================
# Passwordless OTP sign-in for the Agent Portal. Same User table as
# citizens/reviewers — the :agent devise scope just gives agents a
# dedicated, correctly-branded login door instead of forcing them
# through /citizens/sign_in.
#
# Auth flow (mirrors Citizens::SessionsController):
#   GET  /ajan/konekte          → redirects to /ajan/konekte-kod
#   GET  /ajan/konekte-kod      → email/BonID input form
#   POST /ajan/konekte-kod      → generate OTP, send email, go to verify
#   GET  /ajan/verifye-kod      → 6-digit code input form
#   POST /ajan/verifye-kod      → verify code, sign_in(:agent), go to tablo
#   POST /ajan/voye-kod         → resend code
#
# Gates on verify (order matters — fail cheap first):
#   1. OTP valid (CitizenOtpService.verify!)
#   2. Must hold an agent-tier rolify role
#   3. Must be bound to a partner
#   4. BonID must be verified
module Ajan
  class SessionsController < Devise::SessionsController
    layout :sessions_layout
    helper AjanHelper
    respond_to :html

    before_action :rate_limit_otp_requests, only: %i[create_otp verify_otp]

    # =========================================================
    # Password login is disabled — always route to OTP
    # =========================================================

    # GET /ajan/konekte
    def new
      redirect_to ajan_otp_sign_in_path
    end

    # POST /ajan/konekte
    def create
      redirect_to ajan_otp_sign_in_path,
                  notice: tt(:msg_use_code)
    end

    # =========================================================
    # OTP (Passwordless) Login Flow
    # =========================================================

    # GET /ajan/konekte-kod
    def otp_sign_in
      render :new_otp
    end

    # POST /ajan/konekte-kod
    def create_otp
      email = params.dig(:agent, :email)&.strip&.downcase

      if email.blank? || !email.include?("@")
        return redirect_to ajan_otp_sign_in_path,
                           alert: tt(:msg_bad_email)
      end

      user = User.find_by("LOWER(email) = ?", email)

      # Only agents get a code, but every email goes on to the code page
      # with the same message, so this can't be used to find out who has an
      # agent account. A wrong address simply never receives a code.
      session[:pending_agent_email] = email
      unless user && agent_account?(user)
        session.delete(:pending_agent_id)
        return redirect_to ajan_verify_otp_path, notice: tt(:msg_sent)
      end

      CitizenOtpService.new(user).generate!(
        fingerprint: request_fingerprint,
        mailer: Ajan::AjanMailer
      )

      session[:pending_agent_id] = user.id

      # No email in the URL (logs, browser history): the page reads the session
      redirect_to ajan_verify_otp_path, notice: tt(:msg_sent)
    rescue => e
      Rails.logger.error("[Ajan::Sessions] OTP generation failed: #{e.message}")
      redirect_to ajan_otp_sign_in_path,
                  alert: tt(:msg_send_failed)
    end

    # GET/POST /ajan/verifye-kod
    def verify_otp
      @pending_email = session[:pending_agent_email]
      user = User.find_by(id: session[:pending_agent_id])

      # Nothing started (or it expired): back to the email step
      unless user || @pending_email.present?
        return redirect_to ajan_otp_sign_in_path, alert: tt(:msg_session_over)
      end

      if request.post? && params[:otp].present?
        if user && CitizenOtpService.new(user).verify!(params[:otp].to_s, fingerprint: request_fingerprint)
          session.delete(:pending_agent_email)
          sign_in_agent(user)
        else
          # Same answer for a wrong code and an email with no agent account
          flash.now[:alert] = tt(:msg_bad_code)
          render :verify_otp, status: :unprocessable_entity
        end
      else
        render :verify_otp
      end
    end

    # POST /ajan/voye-kod
    def resend_otp
      user = User.find_by(id: session[:pending_agent_id])

      unless user
        # No agent behind this email (or nothing started): same reply as a resend
        return redirect_to ajan_otp_sign_in_path, alert: tt(:msg_session_over) if session[:pending_agent_email].blank?
        return redirect_to ajan_verify_otp_path, notice: tt(:msg_resent)
      end

      CitizenOtpService.new(user).generate!(
        fingerprint: request_fingerprint,
        mailer: Ajan::AjanMailer
      )
      flash[:notice] = tt(:msg_resent)
      redirect_to ajan_verify_otp_path
    rescue => e
      Rails.logger.error("[Ajan::Sessions] OTP resend failed: #{e.message}")
      redirect_to ajan_verify_otp_path, alert: tt(:msg_send_failed)
    end

    # DELETE /ajan/dekonekte
    def destroy
      # Team page: "Signed out · 1h ago"
      User.find_by(id: session[:ajan_user_id])&.record_portal_sign_out! if session[:ajan_user_id].is_a?(Integer)
      signed_out = sign_out(resource_name)
      session.delete(:ajan_user_id)
      session.delete(:ajan_session_version)
      flash[:notice] = tt(:msg_signed_out) if signed_out
      redirect_to after_sign_out_path_for(resource_name)
    end

    protected

    def after_sign_in_path_for(_resource)
      ajan_tablo_path
    end

    def after_sign_out_path_for(_resource_or_scope)
      ajan_otp_sign_in_path
    end

    private

    # Post-OTP sign-in: enforce the remaining gates (partner + BonID)
    # then sign in the :agent scope. Role check already ran in create_otp.
    def sign_in_agent(user)
      unless user.partner_id.present?
        session.delete(:pending_agent_id)
        return redirect_to ajan_otp_sign_in_path,
                           alert: tt(:msg_no_team)
      end

      unless user.bonid_verified?
        session.delete(:pending_agent_id)
        return redirect_to ajan_otp_sign_in_path,
                           alert: tt(:msg_not_verified)
      end

      sign_in(:agent, user)
      # Open in the person's saved language (like citizens)
      I18n.locale = session[:lang] = user.portal_locale
      # Mirror the agent identity into a plain session key so Ajan::ApplicationController
      # can resolve the current agent even when warden's :agent scope fails to
      # rehydrate across redirects (seen in practice on tunnelled ngrok sessions).
      session[:ajan_user_id] = user.id
      # Team → change role / suspend / remove bumps this and ends the session
      session[:ajan_session_version] = user.staff_session_version
      session.delete(:pending_agent_id)

      redirect_to after_sign_in_path_for(user),
                  notice: tt(:msg_welcome, name: user.first_name.presence || user.full_name)
    rescue => e
      Rails.logger.error("[Ajan::Sessions] sign-in failed: #{e.class} - #{e.message}")
      redirect_to ajan_otp_sign_in_path,
                  alert: tt(:msg_failed)
    end

    def tt(key, **opts)
      t("ajan.signin.#{key}", **opts)
    end

    # Sign-in pages share the citizen/partner sign-in look; anything else
    # in this controller keeps the agent layout.
    def sessions_layout
      %w[otp_sign_in verify_otp].include?(action_name) ? "citizen_auth" : "ajan"
    end

    def agent_account?(user)
      return false unless user

      # Suspended members (Team → Suspend) get no code, with the same reply
      return false unless user.active?

      agent_keys = ::GovernmentRoleConstants.agent_role_keys
      (user.roles.pluck(:name) & agent_keys).any?
    end

    def request_fingerprint
      "#{request.remote_ip}-#{request.user_agent}"
    end

    def rate_limit_otp_requests
      return if Rails.env.development? || Rails.env.test?

      key = "ajan_otp_attempts:#{request_fingerprint}"
      count = Rails.cache.fetch(key, expires_in: 15.minutes) { 0 }

      if count >= 10
        render plain: tt(:msg_too_many), status: :too_many_requests
        return
      end

      Rails.cache.write(key, count + 1, expires_in: 15.minutes)
    end
  end
end
