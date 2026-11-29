# frozen_string_literal: true

# Partner invoices (facture) for completed top-ups.
#  * partners: legal name + NIF for the buyer block (set in Settings); the
#    buyer address is the partner's structured Address.
#  * invoices: one per completed top-up payment, numbered in one unbroken
#    series (sequence, allocated under an advisory lock), with the seller,
#    buyer and amounts frozen at issue so a re-download never changes.
class CreateInvoices < ActiveRecord::Migration[8.0]
  def change
    add_column :partners, :billing_legal_name, :string
    add_column :partners, :nif, :string

    create_table :invoices do |t|
      t.references :partner, null: false, foreign_key: true
      t.references :partner_payment, null: false, foreign_key: true, index: { unique: true }
      t.integer :sequence, null: false
      t.string :number, null: false
      t.datetime :issued_at, null: false
      t.string :currency, null: false
      t.decimal :credits, precision: 12, scale: 2, null: false
      t.decimal :unit_price, precision: 14, scale: 4, null: false
      t.decimal :subtotal, precision: 14, scale: 2, null: false
      t.decimal :tca_rate, precision: 5, scale: 2, null: false, default: 0
      t.decimal :tca_amount, precision: 14, scale: 2, null: false, default: 0
      t.decimal :total, precision: 14, scale: 2, null: false
      # USD ↔ HTG on the payment date (frozen): MonCash orders' own rate;
      # for USD invoices also the HTG equivalent printed under the total
      t.decimal :exchange_rate, precision: 12, scale: 4
      t.decimal :htg_equivalent, precision: 14, scale: 2
      t.string :tca_notice
      t.jsonb :seller, null: false, default: {}
      t.jsonb :buyer, null: false, default: {}
      t.timestamps
    end
    add_index :invoices, :sequence, unique: true
    add_index :invoices, :number, unique: true
  end
end
