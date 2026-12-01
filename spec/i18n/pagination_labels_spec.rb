# frozen_string_literal: true

require "rails_helper"

# Kaminari ships English labels only; every paginated page in fr/ht raised
# Translation missing: fr.views.pagination.next (citizen Activity page).
RSpec.describe "Pagination labels" do
  %i[en fr ht].each do |locale|
    it "has every label Kaminari renders in #{locale}" do
      %w[first last previous next truncate].each do |key|
        expect { I18n.t("views.pagination.#{key}", locale: locale, raise: true) }.not_to raise_error
      end
    end
  end
end
