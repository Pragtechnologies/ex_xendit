# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

ExXendit is an Elixir SDK (Hex package `ex_xendit`) wrapping the [Xendit API](https://developers.xendit.co/api-reference/), built on `Req`/`Finch`.

## Setup

Config imports `config/config.secret.exs` in dev and test, so it must exist before anything compiles:

```bash
cp config/config.secret.backup.exs config/config.secret.exs   # then set secret_key/public_key
mix deps.get
```

`*.secret.exs` is gitignored. CI copies the backup file as-is (placeholder keys), so CI tests run purely from recorded cassettes.

## Commands

```bash
mix test                                         # run all tests
mix test test/ex_xendit/payout_test.exs          # one file
mix test test/ex_xendit/payout_test.exs:12       # one test by line
mix coveralls                                    # tests + coverage (must stay at 100%)
mix credo                                        # lint (must be clean)
mix dialyzer                                     # type checks (PLT in priv/plts/)
mix check                                        # alias: coveralls (test env) + dialyzer + credo
mix format
```

Before a PR: coverage at 100%, credo clean, dialyzer clean (per README; CI runs coveralls + credo only).

## Architecture

Version 2 calls only Xendit's current APIs. Do not add a call to an endpoint Xendit marks legacy (check https://docs.xendit.co/llms.txt and the page itself).

Two HTTP layers:

- `lib/ex_xendit/client.ex` (`ExXendit.Client`): the layer for everything new. `get/2`, `post/4`, `patch/4` return `{:ok, map}` or `{:error, %ExXendit.Error{}}`; a bare JSON array comes back as `%{"data" => list}`. Options per call: `:secret_key`, `:base_url`, `:api_version` (default `"2024-11-11"`), `:for_user_id`, `:with_split_rule`, `:params`; app config is the fallback. Every write takes an idempotency key. Retries: GET on transport errors and 408/429/5xx, writes only on 429.
- `lib/ex_xendit.ex` (`ExXendit`): the older layer, used only by `Customer`, `Transaction` and `ForeignExchange`. Returns `Req`'s `{:ok, %Req.Response{}}` untouched. `parse_headers/2` maps `:sub_account_id`, `:idempotency_key`, `:api_version` to headers.

Modules on `ExXendit.Client`:

| Module | Xendit API | Notes |
| --- | --- | --- |
| `PaymentRequest`, `Payment`, `Refund` | Payments API v3 | `Refund.list/2` finds a refund by your own `reference_id` |
| `Session` | Payment Sessions (`/sessions`) | cards through the hosted page or Components |
| `PaymentToken` | `/v3/payment_tokens` | saved cards; no create function on purpose |
| `Subscription`, `Subscription.Cycle` | `/recurring/plans`, `api-version: 2026-01-01` | plans and cycles |
| `Payout` | `/v3/payouts`, `api-version: 2025-09-01` | minor units on the wire, nothing converted |
| `Balance` | `/balance` | answers minor units |
| `Account`, `SplitRule` | xenPlatform | get, list, update of accounts are on `/v2/accounts` |
| `Webhook` | | token check and parser for all of the above |

They return structs with status atoms and the decoded body in `:raw`. Modules whose API needs another `api-version` than the client's default set it themselves with `Keyword.put_new/3`, so a caller can still override it.

Money is integer minor units everywhere; `ExXendit.Money` converts to the major units Xendit puts on the wire (payouts are the exception: already minor units), and floats are refused as input. `ExXendit.Params` (internal) builds request bodies, converts `amount` and `items[].net_unit_amount`, and checks ids before they go into a path.

Card data never passes through the library: `ExXendit.Params.body/3` refuses any body that holds `card_number`, `cvn`, `cvv` or `card_details` at any depth (`CARD_DATA_NOT_ALLOWED`). Build every new request body with it, and do not add an endpoint that takes a card number.

### Conventions for new endpoints

- Build on `ExXendit.Client`; return a struct with a `from_map/1` that accepts any map and never raises (unknown status becomes `:unknown`, never `String.to_atom/1`).
- `@moduledoc` links the Xendit docs page; every public function has `@doc` with an example and an `@spec` (dialyzer runs).
- A new webhook event goes into `@events` in `lib/ex_xendit/webhook.ex`, the table in its `@moduledoc`, and the `Event` type.
- Record a CHANGELOG entry and bump `@version` in `mix.exs` for releases.

## Tests

Tests use ExVCR with the Finch adapter (`use ExVCR.Mock, adapter: ExVCR.Adapter.Finch`). Each test module sets its own cassette dir in `setup` (`test/cassettes/<product>/`; Transaction uses the root `test/cassettes/`) and wraps calls in `use_cassette "name"`. A missing cassette triggers a real API call with the keys in `config.secret.exs` and records the result — use a Xendit test-mode key. To record, run one test file with `XENDIT_RECORD=1`; without it the suite never reaches the network (strict mode, placeholder key). `test/test_helper.exs` filters the `authorization` header and scrubs cassettes after a recording, and `test/ex_xendit/cassette_secrets_test.exs` fails if a cassette holds a key.

Recording only reaches the paths in the allowlist in `test/test_helper.exs`; add a new endpoint's path there first. A failed recording run can leave an empty cassette file behind: delete it before recording again. Pace live calls (5 seconds apart), or Cloudflare answers 429. Keep recipients and customers synthetic, and mask anything a person typed on a Xendit page (the cardholder email and phone in `test/cassettes/cards/`).

Three kinds of tests sit side by side: stubbed tests through `ExXendit.Test.Stub` (`*_test.exs` per module), replay tests of recorded cassettes (`e_wallet_v3`, `xen_platform_live`, `cards_live`, `payouts_live`), and hand-written webhook fixtures in `test/fixtures/webhooks/` (no real delivery was captured).
