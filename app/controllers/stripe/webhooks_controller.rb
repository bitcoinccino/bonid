# frozen_string_literal: true

module Stripe
  class WebhooksController < ActionController::API
    # Handles incoming Stripe webhooks for credit top-ups.
    # NB: inside `module Stripe`, plain `Rails` means Stripe::Rails (the gem),
    # so always write ::Rails here.
    def create
      payload    = request.body.read
      sig_header = request.headers["Stripe-Signature"]

      event = Stripe::Webhook.construct_event(
        payload,
        sig_header,
        ENV.fetch("STRIPE_WEBHOOK_SECRET", nil)
      )

      case event.type
      when "checkout.session.completed", "checkout.session.async_payment_succeeded"
        handle_checkout_session(event.data.object)
      when "checkout.session.async_payment_failed", "checkout.session.expired"
        StripeTopUpFulfillment.fail!(event.data.object, reason: event.type)
      when "invoice.payment_succeeded"
        handle_invoice_payment_succeeded(event.data.object)
      else
        ::Rails.logger.info("[StripeWebhook] Unhandled event: #{event.type}")
      end

      render json: { status: "ok" }
    rescue JSON::ParserError, Stripe::SignatureVerificationError => e
      ::Rails.logger.error("[StripeWebhookError] #{e.class}: #{e.message}")
      render json: { error: e.message }, status: :bad_request
    end

    private

    # Card top-up: credit the wallet once per session (StripeTopUpFulfillment).
    # (This used to look up partners.stripe_session_id, a column that doesn't
    # exist, and never added credits.)
    def handle_checkout_session(session)
      result = StripeTopUpFulfillment.call(session)
      ::Rails.logger.info("[StripeWebhook] checkout #{session.id}: #{result.status}")
    end

    def handle_invoice_payment_succeeded(invoice)
      partner = Partner.find_by(stripe_customer_id: invoice.customer)
      ::Rails.logger.info("[StripeWebhook] Payment succeeded for Partner ##{partner&.id}")
    end
  end
end
