# ExXendit
[![License](https://img.shields.io/hexpm/l/ex_xendit.svg)](http://www.apache.org/licenses/LICENSE-2.0)
[![Version](https://img.shields.io/hexpm/v/ex_xendit.svg)](https://hex.pm/packages/ex_xendit)
[![CI](https://github.com/pragtechnologies/ex_xendit/actions/workflows/elixir.yml/badge.svg)](https://github.com/pragtechnologies/ex_xendit/actions/workflows/elixir.yml)

[Docs](https://hexdocs.pm/ex_xendit)

ExXendit is an elixir sdk for [Xendit](https://www.xendit.com). 


## Installation
Put this in your `mix.exs` and run `mix deps.get`.

```elixir
def deps do
  [
    {:ex_xendit, "~> 2.0"}
  ]
end
```

## Usage

Before you use, you need to have credentials in Xendit. Check guide [here](https://developers.xendit.co/api-reference/#authentication).

Once done, add your credentials inside your configs. 

```
config :ex_xendit,
  base_url: "https://api.xendit.co",
  secret_key: "REPLACE WITH YOUR SECRET KEY",
  public_key: "REPLACE WITH YOUR PUBLIC KEY"
```

The config is the fallback. The Payments API v3 modules also take the key per
call (`secret_key: "..."`), for applications that hold more than one Xendit
account.

## Payments API v3 (GCash, Maya)

`ExXendit.PaymentRequest`, `ExXendit.Payment`, `ExXendit.Refund` and
`ExXendit.Webhook` cover Xendit's current Payments API. They return
`{:ok, struct}` or `{:error, %ExXendit.Error{}}`, amounts are integers in minor
units (centavos for PHP), and every write takes an idempotency key.

```elixir
{:ok, payment} =
  ExXendit.PaymentRequest.create(
    %{
      reference_id: "order-1001",
      country: "PH",
      currency: "PHP",
      amount: 125_000,
      channel_code: "GCASH",
      channel_properties: %{
        success_return_url: "https://example.com/pay/success",
        failure_return_url: "https://example.com/pay/failure",
        cancel_return_url: "https://example.com/pay/cancel"
      }
    },
    "order-1001-attempt-1"
  )

ExXendit.Payment.redirect_url(payment)
#=> the URL to send the customer to

# Later, in your webhook controller:
case ExXendit.Webhook.construct_event(params, conn.req_headers, callback_token: token) do
  {:ok, %{type: :payment_capture, data: %ExXendit.Payment{} = paid}} ->
    # Read it again from Xendit before you deliver, then refund if needed:
    {:ok, %{status: :succeeded}} = ExXendit.Payment.get(paid.id)

    ExXendit.Refund.create(
      %{payment_id: paid.id, reference_id: "refund-1001", reason: "REQUESTED_BY_CUSTOMER"},
      "refund-1001"
    )

  {:error, %ExXendit.Error{kind: :invalid_token}} ->
    # not from Xendit
    :refuse
end
```

Xendit does not sign webhooks: the token in `x-callback-token` is the only
check, so always read the payment again. Xendit also does not deduplicate
payment requests on the idempotency key; see `ExXendit.Client`.

## xenPlatform: sub-accounts and split rules

```elixir
{:ok, account} =
  ExXendit.Account.create(
    %{
      name: "Example Clinic",
      email: "owner@example.com",
      identity: %{country_of_incorporation: "PH", entity_type: "CORPORATION"}
    },
    "clinic-1001-account"
  )

{:ok, rule} =
  ExXendit.SplitRule.create(
    %{
      name: "Platform fee 525 bps",
      routes: [
        %{
          percent_bps: 525,
          currency: "PHP",
          destination_account_id: platform_business_id,
          reference_id: "platform-fee"
        }
      ]
    },
    "split-rule-platform-fee-v1"
  )

# Take a payment for the sub-account; the fee goes to the platform when it settles.
ExXendit.PaymentRequest.create(params, "order-1001-attempt-1",
  for_user_id: account.id,
  with_split_rule: rule.id
)
```

## Cards, saved cards and subscriptions

A card number never reaches your server: the customer enters it on Xendit's
hosted page or in Xendit Components, through a session. The library refuses
any request that carries one (`CARD_DATA_NOT_ALLOWED`).

```elixir
# 1. A card payment that also saves the card.
{:ok, session} =
  ExXendit.Session.create(
    %{
      reference_id: "order-1001",
      session_type: "PAY",
      mode: "PAYMENT_LINK",          # or "COMPONENTS" with components_configuration
      currency: "PHP",
      country: "PH",
      amount: 125_000,               # integer minor units
      customer_id: "cust-...",
      allowed_payment_channels: ["CARDS"],
      allow_save_payment_method: "FORCED",
      success_return_url: "https://example.com/pay/success",
      cancel_return_url: "https://example.com/pay/cancel"
    },
    "order-1001-session-1"
  )

session.payment_link_url
#=> send the customer there; 3DS happens on Xendit's side

# 2. After the payment_session.completed webhook, read the session again.
{:ok, session} = ExXendit.Session.get(session.id)
{:ok, token} = ExXendit.PaymentToken.get(session.payment_token_id)
token.card.masked_number

# 3. Charge the saved card later.
ExXendit.PaymentRequest.create(
  %{
    reference_id: "order-1002",
    payment_token_id: token.id,
    country: "PH",
    currency: "PHP",
    amount: 125_000,
    channel_properties: %{card_on_file_type: "MERCHANT_UNSCHEDULED", transaction_sequence: "SUBSEQUENT"}
  },
  "order-1002-attempt-1"
)

# 4. A monthly plan on the saved card (Subscriptions, api-version 2026-01-01).
{:ok, plan} =
  ExXendit.Subscription.create(
    %{
      reference_id: "clinic-1001-network",
      customer_id: "cust-...",
      currency: "PHP",
      amount: 499_900,
      schedule: %{interval: "MONTH", interval_count: 1, anchor_date: "2027-01-01T00:00:00Z"},
      payment_tokens: [%{payment_token_id: token.id, rank: 1}],
      failed_cycle_action: "STOP"
    },
    "clinic-1001-network-plan-1"
  )

{:ok, %{cycles: cycles}} = ExXendit.Subscription.list_cycles(plan.id)
```

A customer without a saved card starts a plan through a session with
`session_type: "SUBSCRIPTION"` and a `:subscription` schedule. The plan is
confirmed by the `recurring.plan.activated` webhook; each cycle reports with
`recurring.cycle.*` events. Plans made with the legacy Subscriptions version
(`2022-04-10`, payment methods `pm-...`) are not handled by version 2.

## Payouts

```elixir
{:ok, balance} = ExXendit.Balance.get("PHP")   # integer minor units

{:ok, payout} =
  ExXendit.Payout.create(
    %{
      reference_id: "payout-2027-01-08-org-1001",
      payout_details: %{source_currency: "PHP", destination_currency: "PHP", source_amount: 1_250_000},
      recipient: %{
        type: "INDIVIDUAL",
        given_name: "Test",
        surname: "Doctor",
        relationship: "SUPPLIER",
        address: %{country: "PH", city: "Cebu City", street_line_1: "1 Example Street"},
        account_details: %{
          currency: "PHP",
          account_country: "PH",
          account_holder_name: "Test Doctor",
          account_number: "09170000000",
          routing_type_1: "WALLET",
          routing_value_1: "PH_GCASH"
        }
      },
      source_of_fund: "BUSINESS_REVENUE",
      purpose_code: "MEDICAL"
    },
    "payout-2027-01-08-org-1001"
  )

payout.status
#=> :accepted; the result comes with the v3_payout.succeeded or v3_payout.failed webhook
```

An e-wallet payout is accepted only for a recipient of type `"INDIVIDUAL"`. A
bank is `routing_type_1: "SWIFT"` with the bank's SWIFT code. Xendit honors
the idempotency key on payouts: the same key and body return the first payout.

## Version 2 calls no legacy Xendit API

Version 2 removed `ExXendit.EWallet`, `ExXendit.CreditCard`,
`ExXendit.Payout`, `ExXendit.XenPlatform` and the legacy plan functions of
`ExXendit.Subscription` (that module now speaks Subscriptions
`api-version: 2026-01-01` only). An application that still needs them stays on
`{:ex_xendit, "~> 0.1"}`.

### If you run a xenPlatform integration on 0.1.x: before 1 February 2027

Source: https://docs.xendit.co/docs/xp-migration-guide and
https://docs.xendit.co/docs/xenplatform-v3-api-migration-guide (read 26 Dec 2026).

From 1 February 2027 Xendit supports only sub-accounts created through the
Accounts API (`POST /v3/accounts`) and pauses moving funds between accounts
(`/transfers`). Xendit does not migrate anything by itself. For a platform that
creates `OWNED` sub-accounts and collects its fee with transfers:

1. Give the API key the "Account Write" permission and set the "Account
   Verification Status" webhook URL on the platform account.
2. Create a new sub-account for every sub-merchant with
   `ExXendit.Account.create/3`. Each one gets a new id and new API keys; the
   transaction history and the activated payment methods do not carry over.
3. Each sub-merchant verifies the account and accepts the terms in the Xendit
   Dashboard (KYC can no longer be submitted by API). Take live payments for a
   sub-account only after the `account.verification` webhook reports
   `kyc_status: :passed`. That webhook is not sent again:
   `ExXendit.Account.get_verification/2` is the fallback.
4. Replace every fee transfer with a split rule (`ExXendit.SplitRule.create/3`)
   and send its id with each payment (`with_split_rule:`). A refund does not
   return the split.
5. Handle the `account.suspended` family and `split.payment` webhooks.
6. Withdraw or move the balance of the old `OWNED` accounts.

The legacy account APIs cannot be used together with the Accounts API, so plan
the switch per platform account, not per sub-merchant.

## Developers

To contribute to this project:

- Fork this project and clone in your machine
- Copy `config.secret.backup.exs` to `config.secret.exs` then set your credentials
- Look for new updates at [Xendit API Docs](https://developers.xendit.co/api-reference/)
- Follow code pattern 

Before you submit pull request:

- Run `mix coveralls`. Be sure coverage is at 100%
- Run `mix credo`. Be sure everything is clean.
- Run `mix dialyzer`. Be sure everything is good.
- Or run all three with `mix check`.

Tests replay recorded cassettes and never reach Xendit. To record a new
cassette, put a test-mode key in `config.secret.exs` and run one test file with
`XENDIT_RECORD=1`. The Authorization header is removed from every recording,
and `test/ex_xendit/cassette_secrets_test.exs` fails if a cassette holds a key.


## License 
Copyright (c) 2023 Noel Del Castillo

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at 

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
