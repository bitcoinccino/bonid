# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Admin verified-citizen demographics", type: :request do
  before do
    # Skip the session-based guidelines gate in Admin::ApplicationController
    allow_any_instance_of(Admin::DashboardsController).to receive(:ensure_guidelines_confirmed).and_return(true)

    user = create(:user)
    user.update_columns(sex: User.sexes[:female], dob: 30.years.ago.to_date)
    sub = create(:identity_submission, user: user, country_of_residence: "HT")
    sub.update_columns(status: IdentitySubmission.statuses[:approved])
  end

  it "shows the breakdown on the admin dashboard charts" do
    sign_in create(:admin_user), scope: :admin_user
    get charts_admin_dashboards_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("Verified Citizens", "Sex × Age", "18–20", "21–64", "Haiti by department",
                                     "Diaspora by country", "Download CSV")
  end

  it "downloads the masked CSV" do
    sign_in create(:admin_user), scope: :admin_user
    get demographics_admin_dashboards_path(format: :csv)

    expect(response.media_type).to eq("text/csv")
    rows = CSV.parse(response.body, headers: true)
    expect(rows.headers).to eq(%w[residence country department commune sex age_bracket citizens])
    expect(rows.map { |r| r["citizens"] }).to eq([ "< 5" ])
  end

  it "is admin only" do
    get demographics_admin_dashboards_path(format: :csv)
    expect(response).not_to have_http_status(:ok)
  end
end
