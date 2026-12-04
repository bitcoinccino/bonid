# frozen_string_literal: true

# Plain-English names for permission codes, so citizens see "Phone number"
# instead of "phone" and "Photo and face check" instead of "identity:verify".
module ConsentScopeLabelsHelper
  SCOPE_LABELS = {
    "profile"                         => "Name, date of birth and photo",
    "email"                           => "Email address",
    "phone"                           => "Phone number",
    "address"                         => "Home address",
    "identity:verify"                 => "Photo and face check",
    "verifications:verify_identity"   => "Whether your BonID is verified",
    "identity:details"                => "All your BonID information",
    "civil"                           => "Birth and family records",
    "health"                          => "Health information",
    "physical"                        => "Physical description",
    "tax"                             => "Tax ID number",
    "emergency_contacts"              => "Emergency contacts",
    "social"                          => "Social media accounts",
    "crime:status"                    => "Criminal record check",
    "crime:reports"                   => "Police reports about you",
    "crime:certificate"               => "Police record certificate",
    "crime:full"                      => "Full police record"
  }.freeze

  # Remix Icon (4.3.0) for each detail a partner can ask for
  SCOPE_ICONS = {
    "profile"                       => "ri-user-line",
    "email"                         => "ri-mail-line",
    "phone"                         => "ri-phone-line",
    "address"                       => "ri-map-pin-line",
    "identity:verify"               => "ri-user-smile-line",   # live face check
    "verifications:verify_identity" => "ri-shield-check-line",
    "identity:details"              => "ri-id-card-line",
    "civil"                         => "ri-parent-line",
    "health"                        => "ri-heart-pulse-line",
    "physical"                      => "ri-body-scan-line",
    "tax"                           => "ri-government-line",
    "emergency_contacts"            => "ri-contacts-book-line",
    "social"                        => "ri-group-line",
    "crime:status"                  => "ri-shield-user-line",
    "crime:reports"                 => "ri-file-list-3-line",
    "crime:certificate"             => "ri-file-shield-2-line",
    "crime:full"                    => "ri-scales-3-line"
  }.freeze

  # Remix Icon for each request reason (TransactionConsent#purpose_key)
  PURPOSE_ICONS = {
    "account"           => "ri-bank-line",
    "money"             => "ri-exchange-dollar-line",
    "crypto"            => "ri-bit-coin-line",
    "medical"           => "ri-heart-pulse-line",
    "consular"          => "ri-passport-line",
    "civil_registry"    => "ri-file-paper-2-line",
    "tax_service"       => "ri-government-line",
    "identity_issuance" => "ri-id-card-line",
    "land_registry"     => "ri-home-4-line",
    "voter_status"      => "ri-checkbox-circle-line",
    "judicial_record"   => "ri-scales-3-line",
    "default"           => "ri-shield-user-line"
  }.freeze

  def consent_scope_icon(scope) = SCOPE_ICONS.fetch(scope.to_s, "ri-database-2-line")
  def consent_purpose_icon(key) = PURPOSE_ICONS.fetch(key.to_s, PURPOSE_ICONS["default"])

  # Technical scopes that don't share any information on their own.
  HIDDEN_SCOPES = %w[openid].freeze

  # Localized under citizen_portal.consents.scope_labels.* (":" → "_" in
  # keys); SCOPE_LABELS is the English fallback.
  def consent_scope_label(scope)
    fallback = SCOPE_LABELS.fetch(scope.to_s) { scope.to_s.tr(":_", "  ").capitalize }
    I18n.t("citizen_portal.consents.scope_labels.#{scope.to_s.tr(':', '_')}", default: fallback)
  end

  # The same labels in the Partner Portal, minus the citizen's "your" / "you"
  # (partner_portal.verifications.scope_labels.* override the few that need it)
  def partner_scope_label(scope)
    key = scope.to_s.tr(":", "_")
    I18n.t("partner_portal.verifications.scope_labels.#{key}", default: consent_scope_label(scope))
  end

  def visible_consent_scopes(scopes)
    Array(scopes).map(&:to_s) - HIDDEN_SCOPES
  end
end
