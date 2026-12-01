# frozen_string_literal: true

require "rails_helper"

# The default pagination theme is Bootstrap 5 (page-item / page-link) with
# translated labels, and keeps the page's other parameters (e.g. the tab).
RSpec.describe "Default pagination theme", type: :request do
  let(:citizen) { create(:user, :profile_complete, preferred_locale: "fr") }

  it "renders Bootstrap 5 markup in French and keeps the tab" do
    sign_in citizen, scope: :citizen
    get citizens_activity_path(tab: "all", lang: "fr")
    view = controller.view_context

    html = I18n.with_locale(:fr) { view.paginate(Kaminari.paginate_array((1..50).to_a).page(2).per(10)) }

    expect(html).to include('class="pagination pagination-sm')
    expect(html).to include('<li class="page-item active" aria-current="page"><span class="page-link">2</span></li>')
    expect(html).to include("Suivante")
    expect(html).to include("Précédente")
    expect(html).to match(/href="[^"]*page=3[^"]*"/)
    expect(html.scan(/href="([^"]*page=3[^"]*)"/).flatten.first).to include("tab=all")
  end
end
