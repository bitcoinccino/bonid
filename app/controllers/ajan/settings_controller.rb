# frozen_string_literal: true

# Ajan::SettingsController
# ========================
# Minimal agent account settings. v1 scope: change email only. Other account
# surfaces (password, phone, etc.) are added when explicitly asked.
module Ajan
  class SettingsController < Ajan::ApplicationController
    def edit
      @agent = current_agent
    end

    def update
      @agent = current_agent

      # Language card (its own form): save and reload in that language
      locale = params.dig(:user, :preferred_locale).to_s
      if locale.present?
        @agent.update_column(:preferred_locale, locale) if User::CITIZEN_LOCALES.include?(locale)
        I18n.locale = session[:lang] = @agent.portal_locale
        return redirect_to ajan_settings_path(lang: I18n.locale), notice: t("ajan.portal.language_saved")
      end

      new_email = params.dig(:user, :email).to_s.strip.downcase

      if new_email.blank?
        flash.now[:alert] = t("ajan.portal.email_blank")
        return render :edit, status: :unprocessable_entity
      end

      if new_email == @agent.email.to_s.downcase
        flash.now[:alert] = t("ajan.portal.email_same")
        return render :edit, status: :unprocessable_entity
      end

      if User.where.not(id: @agent.id).exists?(email: new_email)
        flash.now[:alert] = t("ajan.portal.email_taken")
        return render :edit, status: :unprocessable_entity
      end

      if @agent.update(email: new_email)
        redirect_to ajan_settings_path, notice: t("ajan.portal.email_changed")
      else
        flash.now[:alert] = @agent.errors.full_messages.to_sentence.presence || t("ajan.portal.email_failed")
        render :edit, status: :unprocessable_entity
      end
    end
  end
end
