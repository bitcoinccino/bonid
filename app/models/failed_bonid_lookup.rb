class FailedBonidLookup < ApplicationRecord
  IDENTITY_MISMATCH = "identity_mismatch"

  belongs_to :officer, optional: true
  # Partner / agent portals: who reported the failure ("Not a Match")
  belongs_to :partner, optional: true
  belongs_to :reported_by, class_name: "User", optional: true

  validates :reason, presence: true
  validates :bonid, presence: true, allow_blank: true

  scope :identity_mismatches, -> { where(reason: IDENTITY_MISMATCH) }
end
