# frozen_string_literal: true

require "rails_helper"

# Paramètres → Gérer les appareils when the list gets long: 5 shown then
# "Voir tout (N)", an accurate count, devices unused for 90 days forgotten,
# and "Retirer" per device.
RSpec.describe "Known devices list", type: :request do
  let(:citizen) { create(:user, :profile_complete, preferred_locale: "fr") }
  let(:sk) { "citizen_portal.settings.devices" }

  def add_device(user, seen: Time.current, ua: "Mozilla/5.0 (Windows NT 10.0) Chrome/120.0")
    user.known_devices.create!(token_digest: SecureRandom.hex(32), user_agent: ua, last_seen_at: seen)
  end

  before { sign_in citizen, scope: :citizen }

  describe "a long list" do
    before { 7.times { |i| add_device(citizen, seen: i.hours.ago) } }

    it "counts every device and shows the 5 most recent, the rest behind Voir tout" do
      get citizens_settings_path
      body = response.body

      expect(body).to include(I18n.t("#{sk}.count", count: 7, locale: :fr))
      expect(body).to include(I18n.t("#{sk}.show_all", count: 7, locale: :fr))

      shown = body[%r{<ul class="list-unstyled mb-0" id="known-devices">.*?</ul>}m]
      more  = body[%r{<ul class="list-unstyled mb-0 collapse" id="known-devices-more">.*?</ul>}m]
      expect(shown.scan("<li ").size).to eq(5)
      expect(more.scan("<li ").size).to eq(2)
    end
  end

  it "has no Voir tout with 5 devices or fewer" do
    3.times { add_device(citizen) }
    get citizens_settings_path
    expect(response.body).not_to include("known-devices-more")
  end

  describe "forgetting unused devices" do
    it "drops devices unused for 90 days when the list is shown" do
      fresh = add_device(citizen, seen: 89.days.ago)
      old   = add_device(citizen, seen: 91.days.ago)

      get citizens_settings_path

      expect(KnownDevice.exists?(fresh.id)).to be(true)
      expect(KnownDevice.exists?(old.id)).to be(false)
      expect(response.body).to include(I18n.t("#{sk}.auto_forget", locale: :fr))
    end

    it "drops them at sign-in too" do
      old = add_device(citizen, seen: 120.days.ago)
      request = instance_double(ActionDispatch::Request, remote_ip: "1.2.3.4", user_agent: "UA", location: nil)
      cookies = ActionDispatch::Request.new(Rails.application.env_config.merge(Rack::MockRequest.env_for("/"))).cookie_jar

      Citizens::DeviceRecognition.new(user: citizen, request: request, cookies: cookies).call

      expect(KnownDevice.exists?(old.id)).to be(false)
    end
  end

  describe "Retirer" do
    it "forgets the device and signs out the other devices" do
      device = add_device(citizen)
      version = citizen.reload.session_version.to_i

      delete citizens_remove_known_device_path(device)

      expect(response).to redirect_to(citizens_settings_path(anchor: "settings-devices-panel"))
      expect(KnownDevice.exists?(device.id)).to be(false)
      expect(citizen.reload.session_version.to_i).to eq(version + 1)
    end

    it "can't remove someone else's device" do
      other = add_device(create(:user))
      delete citizens_remove_known_device_path(other)
      expect(KnownDevice.exists?(other.id)).to be(true)
    end

    it "offers a Retirer button per device, with a confirmation" do
      add_device(citizen)
      get citizens_settings_path
      expect(response.body).to include("settings-device-remove")
      expect(response.body).to include(CGI.escapeHTML(I18n.t("#{sk}.remove_confirm", locale: :fr)))
    end
  end
end
