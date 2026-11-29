# frozen_string_literal: true

# Card top-ups (Stripe Checkout) get a pending PartnerPayment before the
# redirect, keyed by the Checkout Session id, so the webhook (and its
# retries) can credit each session exactly once. The partial unique index on
# the ledger makes a double credit impossible at the database level too.
class AddStripeSessionToPartnerPayments < ActiveRecord::Migration[8.0]
  def change
    add_column :partner_payments, :stripe_session_id, :string
    add_index :partner_payments, :stripe_session_id, unique: true, where: "stripe_session_id IS NOT NULL"

    add_index :credit_ledger_entries, :transaction_id, unique: true,
              where: "entry_type = 'top_up' AND transaction_id IS NOT NULL AND transaction_id <> ''",
              name: "index_credit_ledger_top_ups_once_per_transaction"
  end
end
