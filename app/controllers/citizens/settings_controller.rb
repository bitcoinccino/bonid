# frozen_string_literal: true

# Citizens::SettingsController
# ============================
# Settings page reachable from the topbar profile dropdown, laid out as
# two groups of rows:
#   * Sekirite   — change email, 2FA ("coming soon", inert), known devices
#   * Preferans  — notification_channel in %w[email phone], preferred_locale
#                  in User::CITIZEN_LOCALES (the whole portal renders in it)
#
# Each row's control submits its own PATCH to #update (auto-submit), which
# accepts any combination of fields.
module Citizens
  class SettingsController < BaseController
    SUPPORTED_LOCALES = User::CITIZEN_LOCALES
    # SMS is shelved until the SMS gateway lands — view disables it with a
    # K AP VINI badge, controller refuses it server-side as belt-and-braces.
    NOTIFICATION_CHANNELS = %w[email].freeze

    EMAIL_CHANGE_CACHE_TTL = 15.minutes
    EMAIL_CHANGE_MAX_ATTEMPTS = 5

    def edit
      @citizen = current_citizen
      load_pending_email_change_state
      load_known_devices
    end

    # POST /citizens/settings/email_change/cancel
    # Drops any in-flight email-change request so the citizen can edit the
    # destination email (typo, wrong account) without waiting for the
    # 15-min cache TTL. Re-renders the modal in Phase 1.
    def cancel_email_change
      Rails.cache.delete("email_change:#{current_citizen.id}")
      flash[:reopen_email_modal] = true
      redirect_to citizens_settings_path
    end

    # DELETE /citizens/paramet/sesyon
    # Signs out every other device; this one stays signed in by adopting the
    # new session_version straight away.
    def sign_out_other_devices
      version = current_citizen.revoke_all_citizen_sessions!
      warden.session(:citizen)["session_version"] = version
      redirect_to citizens_settings_path, notice: t("citizen_portal.settings.flash.devices_signed_out")
    end

    # DELETE /citizens/paramet/aparey/:id
    # Forgets one device. Sessions aren't tied to a device, so to actually
    # sign it out every other device is signed out too (this one stays),
    # like the "This wasn't me" link. Not offered for the current device.
    def remove_device
      device = current_citizen.known_devices.find_by(id: params[:id])
      if device.nil? || device.token_digest == current_device_digest
        return redirect_to citizens_settings_path(anchor: "settings-devices-panel")
      end

      device.destroy!
      version = current_citizen.revoke_all_citizen_sessions!
      warden.session(:citizen)["session_version"] = version
      redirect_to citizens_settings_path(anchor: "settings-devices-panel"),
                  notice: t("citizen_portal.settings.flash.device_removed")
    end

    def update
      @citizen = current_citizen
      # handle_email_change re-renders :edit, which lists known devices.
      load_known_devices

      # Apply non-email attrs immediately so locale/notification changes
      # don't get blocked behind an unverified email change.
      simple_attrs = collect_simple_attrs
      apply_simple_attrs!(simple_attrs)

      # A language change takes effect on this response already, so the
      # confirmation flash reads in the language the citizen just picked.
      if simple_attrs[:preferred_locale]
        I18n.locale    = @citizen.portal_locale
        session[:lang] = I18n.locale.to_s
        @_url_options  = nil # rebuild memoized url_options so redirects carry the new lang=
      end

      # Email change goes through a 6-digit code sent to the NEW address.
      requested_email = params.dig(:user, :email).to_s.strip.downcase
      code            = params.dig(:user, :email_change_code).to_s.strip

      if requested_email.present? && requested_email != @citizen.email.to_s.downcase
        return handle_email_change(requested_email, code)
      end

      # Typed their current address into the change-email modal — say so
      # in the modal rather than a generic "No changes".
      if requested_email.present? && simple_attrs.empty?
        return reopen_email_modal_with_error(t("citizen_portal.settings.flash.same_email"), requested_email)
      end

      # No email change in flight — honor the simple-attrs result.
      if simple_attrs.any?
        redirect_to citizens_settings_path, notice: t("citizen_portal.settings.flash.saved")
      else
        redirect_to citizens_settings_path, notice: t("citizen_portal.settings.flash.no_changes")
      end
    end

    private

    # Browsers this citizen has signed in from (see Citizens::DeviceRecognition),
    # newest first, with the one making this request flagged.
    # All devices, most recent first (the view shows 5, then "Voir tout").
    # Stale ones are forgotten here too, never the one in use.
    def load_known_devices
      @current_device_digest = current_device_digest
      stale = @citizen.known_devices.stale
      stale = stale.where.not(token_digest: @current_device_digest) if @current_device_digest
      stale.delete_all
      @known_devices = @citizen.known_devices.order(last_seen_at: :desc).to_a
    end

    def current_device_digest
      token = cookies.encrypted[Citizens::DeviceRecognition::COOKIE]
      token.present? ? KnownDevice.digest(token) : nil
    end

    def collect_simple_attrs
      attrs = {}
      if params.dig(:user, :preferred_locale).present?
        locale = params[:user][:preferred_locale].to_s
        attrs[:preferred_locale] = locale if SUPPORTED_LOCALES.include?(locale)
      end
      if params.dig(:user, :notification_channel).present?
        channel = params[:user][:notification_channel].to_s
        attrs[:notification_channel] = channel if NOTIFICATION_CHANNELS.include?(channel)
      end
      attrs
    end

    def apply_simple_attrs!(attrs)
      return if attrs.empty?
      @citizen.update(attrs)
    end

    # Two-phase: first POST (no code) generates + emails the code; second
    # POST (with code) verifies and commits. State lives in Rails.cache
    # keyed by user_id so concurrent tabs/devices share it without a
    # schema change.
    def handle_email_change(new_email, code)
      if User.where.not(id: @citizen.id).exists?(email: new_email)
        return reopen_email_modal_with_error(t("citizen_portal.settings.flash.email_in_use"), new_email)
      end

      cache_key = email_change_cache_key
      pending   = Rails.cache.read(cache_key)

      if code.blank?
        # Phase 1 — issue and send a new code. Use deliver_now (not _later)
        # so a mailer/template error surfaces to the citizen immediately
        # instead of vanishing into the async worker — the citizen is
        # staring at the screen waiting for this.
        new_code = format("%06d", SecureRandom.random_number(1_000_000))
        Rails.cache.write(
          cache_key,
          { new_email: new_email, code: new_code, sent_at: Time.current.to_i, attempts: 0 },
          expires_in: EMAIL_CHANGE_CACHE_TTL
        )
        begin
          Citizens::CitizenMailer.with(user: @citizen, new_email: new_email, code: new_code)
                                 .email_change_verification.deliver_now
          Rails.logger.info "[Settings] Email-change code issued for user=#{@citizen.id} → #{new_email}"
        rescue StandardError => e
          Rails.logger.error "[Settings] Email-change mail failed for user=#{@citizen.id}: #{e.class} - #{e.message}"
          Rails.cache.delete(cache_key)
          flash.now[:alert] = t("citizen_portal.settings.flash.send_failed")
          @email_change_pending = false
          return render :edit, status: :unprocessable_entity
        end

        @email_change_pending = true
        @pending_new_email    = new_email
        flash.now[:notice] = t("citizen_portal.settings.flash.code_sent", email: new_email)
        return render :edit, status: :ok
      end

      # Phase 2 — verify the code.
      if pending.blank? || pending[:new_email] != new_email
        flash.now[:alert] = t("citizen_portal.settings.flash.code_expired")
        @email_change_pending = true
        @pending_new_email    = new_email
        return render :edit, status: :unprocessable_entity
      end

      if pending[:attempts].to_i >= EMAIL_CHANGE_MAX_ATTEMPTS
        Rails.cache.delete(cache_key)
        flash.now[:alert] = t("citizen_portal.settings.flash.too_many_attempts")
        @email_change_pending = false
        return render :edit, status: :unprocessable_entity
      end

      if pending[:code].to_s != code
        pending[:attempts] = pending[:attempts].to_i + 1
        Rails.cache.write(cache_key, pending, expires_in: EMAIL_CHANGE_CACHE_TTL)
        flash.now[:alert] = t("citizen_portal.settings.flash.code_wrong")
        @email_change_pending = true
        @pending_new_email    = new_email
        return render :edit, status: :unprocessable_entity
      end

      if @citizen.update(email: new_email)
        Rails.cache.delete(cache_key)
        redirect_to citizens_settings_path, notice: t("citizen_portal.settings.flash.email_changed", email: new_email)
      else
        flash.now[:alert] = @citizen.errors.full_messages.to_sentence.presence || t("citizen_portal.settings.flash.email_save_failed")
        @email_change_pending = true
        @pending_new_email    = new_email
        render :edit, status: :unprocessable_entity
      end
    end

    # Re-render Settings with the change-email modal open in Phase 1,
    # the error shown inside it (the page flash sits behind the backdrop)
    # and the typed address kept in the field.
    def reopen_email_modal_with_error(message, typed_email)
      @email_change_pending = false
      @email_modal_error    = message
      @requested_email      = typed_email
      flash.now[:reopen_email_modal] = true
      render :edit, status: :unprocessable_entity
    end

    def load_pending_email_change_state
      pending = Rails.cache.read(email_change_cache_key)
      return unless pending && pending[:new_email].present?
      @email_change_pending  = true
      @pending_new_email     = pending[:new_email]
      # sent_at is stored as unix int — TTL is EMAIL_CHANGE_CACHE_TTL.
      @pending_expires_at    = pending[:sent_at].to_i + EMAIL_CHANGE_CACHE_TTL.to_i
    end

    def email_change_cache_key
      "email_change:#{current_citizen.id}"
    end
  end
end
