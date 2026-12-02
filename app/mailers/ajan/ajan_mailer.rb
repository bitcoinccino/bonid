# frozen_string_literal: true

# Ajan::AjanMailer
# ================
# Agent Portal transactional email. Separate from Citizens::CitizenMailer so
# the OTP code email addresses the recipient as an Ajan (agent), not as a
# BonID citizen — the UX context is their partner role, not their citizen
# identity.
module Ajan
  class AjanMailer < VerifyemMailer
    default from: "ajan@verifyem.ht"
    layout "mailer" # shared Haitian-blue email style (layouts/mailer)

    def otp_login
      @user = params[:user]
      @otp  = params[:otp]
      @email_product = "bonid"

      # In the agent's saved language (same preferred_locale as the portal)
      I18n.with_locale(@user.portal_locale) do
        mail(to: @user.email, subject: t("ajan.portal.mail_subject"))
      end
    end
  end
end
