# frozen_string_literal: true

namespace :invoices do
  desc "Issue factures for completed top-ups that don't have one (oldest payment first). Needs INVOICE_* set."
  task issue_missing: :environment do
    abort "Invoicing not configured; missing: #{Invoicing.missing.join(', ')}" unless Invoicing.ready?

    scope = PartnerPayment.successful.where.missing(:invoice).order(:paid_at, :id)
    issued = 0
    scope.each { |payment| issued += 1 if Invoice.issue_for!(payment) } # in payment order, so numbers follow dates
    puts "Issued #{issued} invoice(s)."
  end
end
