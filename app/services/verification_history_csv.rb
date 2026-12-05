# frozen_string_literal: true

require "csv"

# CSV of a partner's Verifications history (same rows, filters and masking
# as the page), produced line by line so it can be streamed.
class VerificationHistoryCsv
  # A cell starting with one of these is a formula to Excel / Sheets
  FORMULA_START = /\A[=+\-@\t\r]/

  def initialize(history, locale: I18n.locale)
    @history = history
    @locale = locale
  end

  def filename
    "bonid-verifications-#{Time.zone.today.iso8601}.csv"
  end

  # Yields one CSV line at a time (header first). Returns the row count.
  def each_line
    return enum_for(:each_line) unless block_given?

    I18n.with_locale(@locale) do
      yield CSV.generate_line(header)
      count = 0
      @history.each_row do |row|
        yield CSV.generate_line(line(row).map { |v| safe(v) })
        count += 1
      end
      count
    end
  end

  private

  def t(key) = I18n.t("partner_portal.verifications.#{key}")

  def header
    [ t(:col_date), t(:col_citizen), "BonID", t(:col_method), t(:col_outcome), t(:col_staff), t(:csv_cost_usd) ]
  end

  def line(row)
    [
      row.occurred_at&.in_time_zone&.iso8601,
      row.citizen_name.presence || (row.outcome == "failed" ? t(:not_found) : nil),
      row.bonid.present? ? helpers.mask_bonid(row.bonid) : nil,
      t("method_#{row.method}"),
      t("outcome_#{row.outcome}"),
      row.channel == "api" ? t(:automated) : row.staff_name,
      row.credits&.to_s("F")
    ]
  end

  def safe(value)
    value.is_a?(String) && value.match?(FORMULA_START) ? "'#{value}" : value
  end

  def helpers = ApplicationController.helpers
end
