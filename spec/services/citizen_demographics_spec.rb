# frozen_string_literal: true

require "rails_helper"

RSpec.describe CitizenDemographics do
  let(:today) { Date.new(2026, 12, 4) }
  let(:ouest) { create(:department, name: "Ouest") }
  let(:delmas) { create(:commune, name: "Delmas", arrondissement: create(:arrondissement, department: ouest)) }

  # A verified citizen: an approved submission, with sex, birth date and residence
  def citizen(sex:, dob:, country: "HT", department: ouest, commune: delmas)
    user = create(:user)
    user.update_columns(sex: User.sexes[sex], dob: dob)
    sub = create(:identity_submission, user: user, country_of_residence: country)
    sub.update_columns(status: IdentitySubmission.statuses[:approved])
    if country == "HT"
      # Only department + commune matter here; skip the communal-section rules
      Address.insert!({ addressable_type: "User", addressable_id: user.id, department_id: department.id,
                        commune_id: commune.id, country: "Haiti" })
    end
    user
  end

  it "puts every citizen in exactly one age bracket, birthdays included" do
    citizen(sex: :female, dob: today - 18.years)            # 18 today
    citizen(sex: :female, dob: today - 18.years + 1.day)    # 17
    citizen(sex: :male,   dob: today - 21.years)            # 21 today
    citizen(sex: :male,   dob: today - 65.years)            # 65 today
    citizen(sex: :male,   dob: today - 65.years + 1.day)    # 64

    d = described_class.new(today: today)
    expect(d.sex_by_age["female"]).to include("under_18" => 1, "18_20" => 1)
    expect(d.sex_by_age["male"]).to include("21_64" => 2, "65_plus" => 1)
    expect(d.total).to eq(5)
  end

  it "counts a citizen once even with several approved submissions, by the latest residence" do
    user = citizen(sex: :female, dob: today - 30.years)
    # A later approved update: the citizen has since moved to the US
    # (built on another user, then moved over: the model allows one open submission)
    newer = create(:identity_submission)
    newer.update_columns(user_id: user.id, status: IdentitySubmission.statuses[:approved], country_of_residence: "US",
                         created_at: 1.minute.from_now)

    d = described_class.new(today: today)
    expect(d.total).to eq(1)
    expect(d.diaspora).to contain_exactly(include(country: "US", total: 1, female: 1))
    expect(d.departments).to be_empty
  end

  it "skips pending submissions and rolls Haiti up by department and commune" do
    citizen(sex: :female, dob: today - 30.years)
    citizen(sex: :male, dob: today - 40.years)
    create(:identity_submission, country_of_residence: "HT") # pending: not verified

    dept = described_class.new(today: today).departments.first
    expect(dept).to include(name: "Ouest", total: 2, female: 1, male: 1)
    expect(dept[:communes]).to contain_exactly(include(name: "Delmas", total: 2))
  end

  it "masks counts of 1 to 4 in the export cells, with no subtotals" do
    6.times { citizen(sex: :female, dob: today - 30.years) }
    citizen(sex: :male, dob: today - 30.years)

    cells = described_class.new(today: today).masked_cells
    expect(cells).to contain_exactly(
      include(department: "Ouest", commune: "Delmas", sex: "female", age_bracket: "21_64", citizens: 6),
      include(department: "Ouest", commune: "Delmas", sex: "male", age_bracket: "21_64", citizens: "< 5")
    )
  end

  it "masks only 1 to 4" do
    expect([ 0, 1, 4, 5 ].map { |n| described_class.mask(n) }).to eq([ 0, "< 5", "< 5", 5 ])
  end
end
