# frozen_string_literal: true

# Shared Scan BonID primitive for the Agent Portal. Every sector's agent
# uses this as the starting action — the scan result then routes to the
# sector-specific next step (CEP → enroll voter, banking → open account, etc.).
module Ajan
  class ScansController < Ajan::ApplicationController
    # QR camera scan page for agents (partners scan on their dashboard card) — the
    # page itself just renders the scanner UI; the actual BonID lookup POSTs
    # to ajan_bonid_lookups_path via the partner-scanner Stimulus controller.
    # Old address for the camera page: the camera now runs in the
    # dashboard's scan card (same as the Partner Portal).
    def index
      redirect_to ajan_tablo_path(scan: 1)
    end
  end
end
