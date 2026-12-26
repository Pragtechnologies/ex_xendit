# Webhook fixtures

HAND-WRITTEN, not recorded. These bodies follow the examples in Xendit's
documentation (https://docs.xendit.co/apidocs/payment-webhook-notification and
https://docs.xendit.co/apidocs/refund-webhook-notification, read 26 Dec 2026)
with synthetic ids. No webhook URL was set in the Xendit account for this work,
so no real delivery was captured.

The session, payment token and subscription fixtures (`payment_session_*`,
`payment_token_*`, `recurring_*`) are assembled from the schemas on
https://docs.xendit.co/apidocs/webhook-notification-sent-defined-webhook-url-updates-payment-session,
https://docs.xendit.co/apidocs/payment-token-webhook-notification and
https://docs.xendit.co/apidocs/subscription-webhook (read 26 Dec 2026). The
subscription page has no full sample body, so those two are the least certain.
