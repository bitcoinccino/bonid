# frozen_string_literal: true

module Citizens
  # Security notices to a citizen about their own BonID.
  class SecurityMailer < Citizens::BaseMailer
    default from: "bonid@verifyem.ht"

    # Several "Not a Match" answers on this BonID within a day
    # (IdentityMismatchRecorder): someone may be trying to pass as them.
    def repeated_mismatch_alert(user:, attempts:)
      @user = user
      @attempts = attempts

      with_citizen_locale(@user) do
        mail(to: @user.email, subject: t("mailers.security.repeated_mismatch.subject"))
      end
    end
  end
end
