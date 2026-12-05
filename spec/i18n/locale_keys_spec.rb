# frozen_string_literal: true

require "rails_helper"

# YAML reads unquoted keys like `on`, `yes`, `no` as true/false, so the
# translation silently disappears ("Translation missing: …line.on" crashed
# the bell). Every key must stay a string.
RSpec.describe "Locale files" do
  it "have no key that YAML turned into true/false" do
    bad = []
    Dir[Rails.root.join("config/locales/*.yml")].each do |file|
      walk = lambda do |hash, path|
        hash.each do |key, value|
          bad << "#{File.basename(file)}: #{(path + [ key ]).join('.')}" if [ true, false ].include?(key)
          walk.call(value, path + [ key ]) if value.is_a?(Hash)
        end
      end
      walk.call(YAML.load_file(file), [])
    end
    expect(bad).to be_empty, "quote these keys: #{bad.join(', ')}"
  end

  %i[fr ht en].each do |locale|
    it "has the new-device wording in #{locale}" do
      expect { I18n.t("citizen_portal.activity_event.line.device_on", locale: locale, raise: true) }.not_to raise_error
    end
  end
end
