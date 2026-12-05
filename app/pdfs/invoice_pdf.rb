# frozen_string_literal: true

# PDF of a partner Invoice (facture), in French. Everything printed comes
# from the invoice row (frozen at issue), so a re-download is identical.
class InvoicePdf < Prawn::Document
  BLUE = "00209F"
  INK = "0F172A"
  MUTED = "64748B"
  LINE = "E2E8F0"

  def initialize(invoice)
    super(page_size: "A4", margin: [ 48, 48, 56, 48 ], info: { Title: "Facture #{invoice.number}", Creator: "BonID" })
    @invoice = invoice
    @payment = invoice.partner_payment
    font "Helvetica"
    header
    parties
    lines
    totals
    payment_info
    footer
  end

  private

  def money(value, currency = @invoice.currency)
    amount = format("%.2f", value.to_d).gsub(/(\d)(?=(\d{3})+\.)/, '\1 ').tr(".", ",")
    "#{amount} #{currency}"
  end

  def rate_text
    "1 USD = #{format('%.4f', @invoice.exchange_rate.to_d).tr('.', ',')} HTG"
  end

  def header
    text "FACTURE", size: 22, style: :bold, color: BLUE
    move_down 4
    text "N° #{@invoice.number}", size: 11, style: :bold, color: INK
    text "Date d'émission : #{@invoice.issued_at.in_time_zone.strftime('%d/%m/%Y')}", size: 10, color: MUTED
    move_down 18
  end

  def parties
    top = cursor
    width = (bounds.width - 24) / 2
    party(@invoice.seller, "Émetteur", 0, top, width)
    party(@invoice.buyer, "Client", width + 24, top, width)
    move_cursor_to top - 130
  end

  def party(data, title, x, top, width)
    bounding_box([ x, top ], width: width, height: 120) do
      text title.upcase, size: 8, style: :bold, color: MUTED, character_spacing: 0.6
      move_down 4
      text data["name"].to_s, size: 11, style: :bold, color: INK
      lines = Array(data["address_lines"])
      if lines.any?
        lines.each { |line| text line, size: 9, color: INK }
      else
        text "Adresse non communiquée", size: 9, color: MUTED
      end
      move_down 4
      text "NIF : #{data['nif'].presence || 'non communiqué'}", size: 9, color: INK
    end
  end

  def lines
    stroke_color LINE
    stroke_horizontal_rule
    move_down 8
    columns = [ [ "Désignation", 0, 250, :left ], [ "Qté", 250, 60, :right ], [ "Prix unitaire HT", 310, 100, :right ], [ "Montant HT", 410, bounds.width - 410, :right ] ]
    row(columns.map { |label, x, w, align| [ label, x, w, align, :bold, MUTED, 8 ] })
    move_down 6
    stroke_horizontal_rule
    move_down 8
    unit = format("%.4f", @invoice.unit_price.to_d).sub(/0{1,2}\z/, "").tr(".", ",")
    row([
      [ "Crédits BonID prépayés (1 crédit = 1,00 USD)", 0, 250, :left, :normal, INK, 10 ],
      [ format("%.2f", @invoice.credits.to_d).tr(".", ","), 250, 60, :right, :normal, INK, 10 ],
      [ "#{unit} #{@invoice.currency}", 310, 100, :right, :normal, INK, 10 ],
      [ money(@invoice.subtotal), 410, bounds.width - 410, :right, :normal, INK, 10 ]
    ])
    move_down 10
    stroke_horizontal_rule
    move_down 12
  end

  def row(cells)
    top = cursor
    heights = cells.map do |label, x, w, align, style, color, size|
      box = Prawn::Text::Box.new(label, document: self, at: [ x, top ], width: w, align: align, style: style, color: color, size: size)
      box.render
      box.height
    end
    move_cursor_to top - heights.max
  end

  def totals
    x = bounds.width - 240
    total_line("Total HT", money(@invoice.subtotal), x)
    if @invoice.tca_rate.to_d.positive?
      total_line("TCA (#{format('%g', @invoice.tca_rate.to_d)} %)", money(@invoice.tca_amount), x)
    else
      total_line("TCA", money(0), x)
    end
    move_down 4
    total_line("Total TTC", money(@invoice.total), x, bold: true)
    if @invoice.htg_equivalent.present?
      move_down 4
      text "Équivalent : #{money(@invoice.htg_equivalent, 'HTG')} (taux : #{rate_text})", size: 9, color: INK, align: :right
    end
    if @invoice.tca_notice.present?
      move_down 6
      text @invoice.tca_notice, size: 9, style: :italic, color: INK, align: :right
    end
    move_down 18
  end

  def total_line(label, value, x, bold: false)
    top = cursor
    text_box label, at: [ x, top ], width: 120, size: bold ? 11 : 10, style: (bold ? :bold : :normal), color: INK
    text_box value, at: [ x + 120, top ], width: 120, size: bold ? 11 : 10, style: (bold ? :bold : :normal), color: INK, align: :right
    move_cursor_to top - (bold ? 16 : 14)
  end

  def payment_info
    method = { "stripe" => "carte bancaire (Stripe)", "stablecoin" => "stablecoin USDC (Stripe)",
               "moncash" => "MonCash" }[@payment.method_key] || @payment.payment_method
    paid = @payment.paid_at ? @payment.paid_at.in_time_zone.strftime("%d/%m/%Y") : "—"
    text "Payé le #{paid} par #{method}.", size: 9, color: INK
    text "Taux de change : #{rate_text}", size: 9, color: INK if @invoice.currency == "HTG" && @invoice.exchange_rate.present?
    text "Référence de commande : #{@payment.order_id}", size: 9, color: MUTED
    text "Référence de transaction : #{@payment.transaction_id}", size: 9, color: MUTED if @payment.transaction_id.present?
    move_down 24
  end

  def footer
    signatory = @invoice.seller["signatory"]
    text "Cachet et signature", size: 8, style: :bold, color: MUTED
    move_down 4
    text signatory.to_s, size: 10, color: INK if signatory.present?
    text "Facture émise électroniquement par BonID.", size: 8, color: MUTED

    number_pages "Facture #{@invoice.number} — page <page>/<total>", at: [ 0, -20 ], width: bounds.width, align: :center, size: 8, color: MUTED
  end
end
