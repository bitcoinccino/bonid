# frozen_string_literal: true

# A typed BonID lookup first shows a masked "Visual Verification Required"
# card; "Confirm Identity" then reveals the full profile. Confirming takes a
# submission id, so without this any approved citizen's full profile could be
# fetched by posting their id. The id must come from a lookup this same
# session just showed.
module PendingLookupGuard
  extend ActiveSupport::Concern

  PENDING_LOOKUP_KEY = :pending_lookup_submission_ids
  PENDING_LOOKUP_MAX = 10

  private

  def remember_pending_lookup!(submission_id)
    ids = Array(session[PENDING_LOOKUP_KEY]).map(&:to_s) - [ submission_id.to_s ]
    session[PENDING_LOOKUP_KEY] = (ids << submission_id.to_s).last(PENDING_LOOKUP_MAX)
  end

  def pending_lookup?(submission_id)
    Array(session[PENDING_LOOKUP_KEY]).map(&:to_s).include?(submission_id.to_s)
  end

  def forget_pending_lookup!(submission_id)
    session[PENDING_LOOKUP_KEY] = Array(session[PENDING_LOOKUP_KEY]).map(&:to_s) - [ submission_id.to_s ]
  end
end
