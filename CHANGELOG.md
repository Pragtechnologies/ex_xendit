# CHANGELOG

## v2.0.0 (unreleased)

Version 2 calls only Xendit's current APIs. Applications that still need the
legacy e-wallet, card, subscription, payout or xenPlatform calls stay on 0.1.x.

### Removed (breaking)

- `ExXendit.EWallet` (`/ewallets/charges`): use `ExXendit.PaymentRequest` and
  `ExXendit.Refund`
- `ExXendit.XenPlatform` (`POST /v2/accounts`, `/transfers`,
  `/callback_urls`): use `ExXendit.Account` and `ExXendit.SplitRule`. Xendit
  pauses transfers between accounts on 1 February 2027
- `ExXendit.CreditCard` (`/credit_card_charges`): use `ExXendit.Session` and
  `ExXendit.PaymentToken`
- The legacy plan functions of `ExXendit.Subscription` (`/recurring/plans`
  with `api-version: 2022-04-10`, schedules, payment methods): the module now
  speaks `api-version: 2026-01-01` only
- The legacy `ExXendit.Payout` functions (`/v2/payouts`, payout channels):
  the module now speaks Payouts v3 only
- The `:x_api_version` and `:with_split_rule` keys of `t:ExXendit.headers/0`

### Added: Payments API v3

- `ExXendit.PaymentRequest` (`create/3`, `get/2`, `cancel/3`, `simulate/4`)
  for GCash (`GCASH`) and Maya (`PAYMAYA`) payments
- `ExXendit.Payment` (`get/2`, `capture/4`, `cancel/3`, `redirect_url/2`)
  and the `%ExXendit.Payment{}` struct returned for payment requests and payments
- `ExXendit.Refund` (`create/3`, `get/2`) on `/v3/refunds` and the
  `%ExXendit.Refund{}` struct
- `ExXendit.Webhook`: constant-time check of `x-callback-token`, parsing of
  `payment.*`, `payment_request.expiry`, `refund.*`, `account.verification`,
  `account.suspected`, `account.suspended`, `account.cleared` and
  `split.payment` events into structs, a deduplication key per event
- `ExXendit.Error`, the one error value of the new modules, and
  `ExXendit.Client`, their HTTP layer: secret key, base URL and API version per
  call with the app config as fallback, retries only where safe
- Amounts in the new modules are integers in minor units (`ExXendit.Money`)
- Every write of the new modules requires an idempotency key

### Added: xenPlatform

- `ExXendit.Account`: `create/3` on the Accounts API v3 (`POST /v3/accounts`),
  `get/2`, `list/1`, `update/4` and `get_verification/2`, and the
  `%ExXendit.Account{}` struct
- `ExXendit.SplitRule` (`create/3`, `get/2`): flat amounts in minor units,
  percentages in basis points
- `for_user_id:` and `with_split_rule:` options on every call of the new modules

### Added: cards, saved cards, subscriptions

- `ExXendit.Session`: Payment Sessions (`create/3`, `get/2`, `cancel/3`) for
  card payments, saving a card and starting a subscription through Xendit's
  hosted page or Components.
- `ExXendit.PaymentToken`: saved cards as v3 payment tokens (`get/2`,
  `cancel/3`). A saved card is charged with `payment_token_id` in
  `ExXendit.PaymentRequest.create/3`.
- `ExXendit.Subscription` and `ExXendit.Subscription.Cycle`: recurring plans
  on `api-version: 2026-01-01` (`create/3`, `get/2`, `update/4`,
  `deactivate/3`) and their cycles (`list_cycles/2`, `get_cycle/3`,
  `update_cycle/5`, `cancel_cycle/4`, `force_attempt_cycle/4`,
  `simulate_cycle/6`). The legacy Subscriptions version is not supported.
- Webhook events `payment_session.completed`, `payment_session.expired`,
  `payment_token.activation`, `payment_token.failure`, `payment_token.expiry`,
  `recurring.plan.activated`, `recurring.plan.inactivated` and
  `recurring.cycle.created`, `.retrying`, `.succeeded`, `.failed`,
  `.force_attempt_failed`.
- Every request builder refuses card data (`card_number`, `cvn`, `cvv`,
  `card_details`) with `CARD_DATA_NOT_ALLOWED`; there is no function that
  creates a payment token from a card number.
- `items[].net_unit_amount` is converted from integer minor units like
  `amount`.

### Added: payouts

- `ExXendit.Payout` (`create/3`, `get/2`, `cancel/3`) on Payouts v3
  (`/v3/payouts`, `api-version: 2025-09-01`), amounts in integer minor units.
- Webhook events `v3_payout.succeeded`, `.failed`, `.reversed`, `.rejected`
  and `.pending_compliance`.
- `ExXendit.Balance.get/2`: the account balance in integer minor units.
- `ExXendit.Refund.list/2`: the refunds of a payment, to find a refund by your
  own `reference_id`.
- `ExXendit.Client` returns a bare JSON array as `%{"data" => list}`.

### Other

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
