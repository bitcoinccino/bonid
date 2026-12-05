# frozen_string_literal: true

require "rails_helper"

# Real sign-in on the :reviewer Devise scope: no stubbed auth, so a broken
# check in Reviewers::ApplicationController fails here
RSpec.describe "Reviewer analytics", type: :request do
  include Devise::Test::IntegrationHelpers

  let(:reviewer) { create(:user, :verified).tap { |u| u.add_role(:reviewer) } }

  it "opens for a signed-in reviewer, from the sidebar link, with the shared age brackets" do
    sign_in reviewer, scope: :reviewer
    get reviewers_analytics_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include("&lt; 18 / 18–20 / 21–64 / 65+", %(href="#{reviewers_analytics_path}"))
  end

  it "sends a signed-out visitor to the reviewer sign-in" do
    get reviewers_analytics_path
    expect(response).to redirect_to(new_reviewer_session_path)
  end

  it "turns away and signs out a user without the reviewer role" do
    sign_in create(:user, :verified), scope: :reviewer
    get reviewers_analytics_path
    expect(response).to redirect_to(new_reviewer_session_path)

    reviewer # a real reviewer signing in afterwards is unaffected
    sign_in reviewer, scope: :reviewer
    get reviewers_analytics_path
    expect(response).to have_http_status(:ok)
  end

  it "turns away a reviewer whose BonID is not verified" do
    unverified = create(:user).tap { |u| u.add_role(:reviewer) }
    sign_in unverified, scope: :reviewer
    get reviewers_analytics_path
    expect(response).to redirect_to(new_reviewer_session_path)
  end

  it "does not let a citizen session into the reviewer portal" do
    sign_in reviewer, scope: :citizen
    get reviewers_analytics_path
    expect(response).to redirect_to(new_reviewer_session_path)
  end
end
