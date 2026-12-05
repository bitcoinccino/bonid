# frozen_string_literal: true

# Verified-citizen coverage for the BonID admin: sex × age bracket, Haiti by
# department → commune, and the diaspora by country of residence.
#
# A verified citizen is a user with an approved (non-visitor) submission,
# counted once: the latest approved submission says where they live
# (country_of_residence), so a renewal or name change never counts twice.
# Haiti residents are placed by their address's department / commune.
#
# Admin-only. Never show this to partners. Anything that leaves the admin
# screen (the CSV) goes through .mask, which hides counts of 1–4.
class CitizenDemographics
  # Mutually exclusive: every citizen falls in exactly one
  AGE_BRACKETS = %w[under_18 18_20 21_64 65_plus].freeze
  SEXES = %w[female male other].freeze
  MASK_BELOW = 5

  # Age in whole years on `today`, in SQL, for a column holding a date of birth
  def self.age_sql(column, today)
    "DATE_PART('year', AGE(#{ActiveRecord::Base.connection.quote(today)}::date, #{column}))"
  end

  # SQL CASE giving each row its AGE_BRACKETS key ("unknown" without a date of birth)
  def self.bracket_sql(column, today = Time.zone.today)
    age = age_sql(column, today)
    <<~SQL.squish
      CASE WHEN #{column} IS NULL THEN 'unknown'
           WHEN #{age} < 18 THEN 'under_18'
           WHEN #{age} <= 20 THEN '18_20'
           WHEN #{age} <= 64 THEN '21_64'
           ELSE '65_plus' END
    SQL
  end

  # { "under_18" => n, "18_20" => n, "21_64" => n, "65_plus" => n } for a users scope
  def self.age_bracket_counts(users)
    counts = users.reorder(nil).group(Arel.sql(bracket_sql("users.dob"))).count
    AGE_BRACKETS.index_with { |b| counts[b].to_i }
  end

  # "< 5" for 1–4 so no one can be singled out; 0 and 5+ unchanged
  def self.mask(count)
    count.to_i.positive? && count.to_i < MASK_BELOW ? "< #{MASK_BELOW}" : count.to_i
  end

  def initialize(today: Time.zone.today)
    @today = today
  end

  def total = rows.sum { |r| r[:n] }
  def haiti_total = rows.reject { |r| r[:diaspora] }.sum { |r| r[:n] }
  def diaspora_total = rows.select { |r| r[:diaspora] }.sum { |r| r[:n] }

  # { "female" => { "under_18" => n, ... , "unknown" => n }, "male" => ..., "other" => ..., "unknown" => ... }
  def sex_by_age
    @sex_by_age ||= (SEXES + [ "unknown" ]).index_with do |sex|
      (AGE_BRACKETS + [ "unknown" ]).index_with do |b|
        rows.select { |r| r[:sex] == sex && r[:bracket] == b }.sum { |r| r[:n] }
      end
    end
  end

  # Departments by verified total, each with its communes:
  # [{ name:, total:, female:, male:, communes: [{ name:, total:, female:, male: }] }]
  # A missing department or commune is a "Not recorded" row (name nil).
  def departments
    @departments ||= begin
      haiti = rows.reject { |r| r[:diaspora] }
      dept_names = Department.where(id: haiti.map { |r| r[:department_id] }.compact.uniq).pluck(:id, :name).to_h
      commune_names = Commune.where(id: haiti.map { |r| r[:commune_id] }.compact.uniq).pluck(:id, :name).to_h

      haiti.group_by { |r| r[:department_id] }.map do |dept_id, dept_rows|
        communes = dept_rows.group_by { |r| r[:commune_id] }.map do |commune_id, c_rows|
          tally(c_rows).merge(name: commune_names[commune_id])
        end
        tally(dept_rows).merge(name: dept_names[dept_id], communes: sort_rows(communes))
      end.then { |list| sort_rows(list) }
    end
  end

  # [{ country: "US", name: "United States", total:, female:, male: }], largest first
  def diaspora
    @diaspora ||= rows.select { |r| r[:diaspora] }.group_by { |r| r[:country] }.map do |code, c_rows|
      tally(c_rows).merge(country: code, name: ISO3166::Country[code.to_s]&.common_name || code)
    end.then { |list| sort_rows(list) }
  end

  # The finest cells only (area × sex × age bracket), counts masked. No
  # subtotals: a total next to masked cells would let anyone subtract its
  # way back to the hidden numbers.
  def masked_cells
    dept_names = Department.pluck(:id, :name).to_h
    commune_names = Commune.where(id: rows.map { |r| r[:commune_id] }.compact.uniq).pluck(:id, :name).to_h

    rows.group_by { |r| [ r[:diaspora], r[:country], r[:department_id], r[:commune_id], r[:sex], r[:bracket] ] }
        .map do |(diaspora, country, dept_id, commune_id, sex, bracket), c_rows|
          {
            residence: diaspora ? "diaspora" : "haiti",
            country: country,
            department: (dept_names[dept_id] unless diaspora),
            commune: (commune_names[commune_id] unless diaspora),
            sex: sex,
            age_bracket: bracket,
            citizens: self.class.mask(c_rows.sum { |r| r[:n] })
          }
        end
        .sort_by { |c| [ c[:residence], c[:country].to_s, c[:department].to_s, c[:commune].to_s, c[:sex], c[:age_bracket] ] }
  end

  private

  # One grouped query; everything above is rolled up from these rows
  def rows
    @rows ||= ActiveRecord::Base.connection.select_all(<<~SQL).map do |r|
      WITH verified AS (
        SELECT DISTINCT ON (s.user_id) s.user_id, UPPER(COALESCE(NULLIF(s.country_of_residence, ''), 'HT')) AS country
          FROM identity_submissions s
         WHERE s.status = #{IdentitySubmission.statuses[:approved]}
           AND s.submission_type <> #{IdentitySubmission.submission_types[:visitor]}
         ORDER BY s.user_id, s.created_at DESC
      )
      SELECT v.country,
             a.department_id,
             a.commune_id,
             CASE u.sex WHEN #{User.sexes[:female]} THEN 'female' WHEN #{User.sexes[:male]} THEN 'male'
                        WHEN #{User.sexes[:other]} THEN 'other' ELSE 'unknown' END AS sex,
             #{self.class.bracket_sql('u.dob', @today)} AS bracket,
             COUNT(*) AS n
        FROM verified v
        JOIN users u ON u.id = v.user_id
        -- One address per citizen (the newest), so a stray second row never double-counts
        LEFT JOIN LATERAL (
          SELECT department_id, commune_id FROM addresses
           WHERE addressable_type = 'User' AND addressable_id = u.id
           ORDER BY updated_at DESC LIMIT 1
        ) a ON true
       GROUP BY 1, 2, 3, 4, 5
    SQL
      diaspora = r["country"] != "HT"
      { country: r["country"], diaspora: diaspora,
        department_id: (r["department_id"] unless diaspora), commune_id: (r["commune_id"] unless diaspora),
        sex: r["sex"], bracket: r["bracket"], n: r["n"].to_i }
    end
  end

  def tally(list)
    { total: list.sum { |r| r[:n] },
      female: list.select { |r| r[:sex] == "female" }.sum { |r| r[:n] },
      male: list.select { |r| r[:sex] == "male" }.sum { |r| r[:n] } }
  end

  # Largest first; "Not recorded" (no name) last
  def sort_rows(list) = list.sort_by { |x| [ x[:name].nil? ? 1 : 0, -x[:total], x[:name].to_s ] }
end
