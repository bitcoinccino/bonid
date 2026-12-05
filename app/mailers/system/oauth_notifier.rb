# app/mailers/system/oauth_notifier.rb
module System
  class OauthNotifier < VerifyemMailer
    default from: "noreply@verifyem.ht",
            reply_to: "support@verifyem.ht"

    helper ConsentScopeLabelsHelper

    # ✅ Sent to the partner when a citizen gives (or restores) its access.
    # Same rule as consent_revoked: masked BonID only, never the name.
    def consent_approved(consent_grant)
      @grant   = consent_grant
      @partner = @grant&.partner
      return unless @partner&.email.present?

      @approved_at  = @grant.granted_at || Time.current
      @masked_bonid = ApplicationController.helpers.mask_bonid(@grant.citizen&.bonid)
      @email_badge  = "Access granted"

      mail(
        to: @partner.email,
        subject: "Access granted: BonID #{@masked_bonid}"
      )
    end

    # ❌ Sent to the partner when a citizen removes its access.
    # Names the citizen only by masked BonID: the partner may never have
    # been granted the "profile" scope, so the email must not reveal a name.
    def consent_revoked(consent_grant)
      @grant      = consent_grant
      @partner    = @grant&.partner
      return unless @partner&.email.present?

      @revoked_at   = @grant.revoked_at || Time.current
      @deadline     = @revoked_at + 30.days
      @masked_bonid = ApplicationController.helpers.mask_bonid(@grant.citizen&.bonid)
      @email_badge  = "Access removed"

      mail(
        to: @partner.email,
        subject: "Access removed: BonID #{@masked_bonid}"
      )
    end
  end
end
