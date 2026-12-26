# CHANGELOG

## v2.0.0 (unreleased)

The base for Xendit's Payments API v3, beside the existing modules, which
keep working as before.

- Add `ExXendit.PaymentRequest` (`create/3`, `get/2`, `cancel/3`, `simulate/4`)
  for GCash (`GCASH`) and Maya (`PAYMAYA`) payments
- Add `ExXendit.Payment` (`get/2`, `capture/4`, `cancel/3`, `redirect_url/2`)
  and the `%ExXendit.Payment{}` struct returned for payment requests and payments
- Add `ExXendit.Refund` (`create/3`, `get/2`) on `/v3/refunds` and the
  `%ExXendit.Refund{}` struct
- Add `ExXendit.Webhook`: constant-time check of `x-callback-token`, parsing of
  `payment.*`, `payment_request.expiry` and `refund.*` events into the same
  structs, a deduplication key per event
- Add `ExXendit.Error`, the one error value of the new modules, and
  `ExXendit.Client`, their HTTP layer: secret key, base URL and API version per
  call with the app config as fallback, retries only where safe
- Amounts in the new modules are integers in minor units (`ExXendit.Money`)
- Every write of the new modules requires an idempotency key
- Mark `ExXendit.EWallet` and `ExXendit.CreditCard` as legacy in their docs
  (no compiler warnings, no change in behaviour)
- Add `:jason` as a direct dependency; raise the minimum versions of `:req`
  (0.5) and `:finch` (0.19)
- Tests: ExVCR filters now reach the test processes, the Authorization header
  is removed from every cassette, and a test fails if a cassette holds a key
- Fix `mix check`, which could not find the `coveralls` task

## v0.1.10 (2026-08-06)
- Develop `ExXendit.ForeignExchange` (`create_quote`, `get_quote`,
  `create_conversion`, `get_conversion`)
- Add the `:api_version` header

## v0.1.9 (2024-12-16)
- Develop `ExXendit.CreditCard` (`create_charge`, `capture_charge`,
  `get_charge`, `reverse_charge`, `create_refund`)
- Add the `:x_api_version` header

## v0.1.8 (2024-02-19)
- Develop `ExXendit.EWallet.create_refund`

## v0.1.7 (2023-12-15)
- Develop `ExXendit.XenPlatform.set_webhook`

## v0.1.6 (2023-12-06)
- Develop `ExXendit.Subscription.fetch_plan`
- Develop `ExXendit.Subscription.list_plan_cycles`

## v0.1.5 (2023-12-06)
- Develop `ExXendit.Customer.update`

## v0.1.4 (2023-12-04)

- Develop `ExXendit.Subscription.create_plan`
- Develop `ExXendit.Subscription.update_plan`
- Develop `ExXendit.Subscription.deactivate_plan`
- Develop `ExXendit.Customer.create`
- Develop `ExXendit.Customer.get`
- Develop `ExXendit.Customer.get_by_reference_id`

## v0.1.3 (2023-11-24)

- Develop `ExXendit.Payout.create`

## v0.1.2 (2023-11-17)

- Develop `ExXendit.XenPlatform.create_transfer`

## v0.1.1 (2023-11-16)

- Put sub_account_id inside the headers parameters
- Develop `ExXendit.XenPlatform.create_account`
- Develop `ExXendit.EWallet.create_charge`

## v0.1.0 (2023-11-16)

- Develop `ExXendit.Transaction.get`
- Develop `ExXendit.Transaction.list`
- Initial release
