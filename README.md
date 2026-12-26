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

The older modules (`ExXendit.EWallet`, `ExXendit.CreditCard` and the others)
call Xendit's legacy APIs and are unchanged.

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
