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

- `lib/ex_xendit.ex` — the only HTTP layer. Exposes `get/2,3`, `post/2,3`, `patch/2,3` (no DELETE yet). Each builds a `Req` request from `:base_url`, adds Basic auth from `:secret_key` (key as username, empty password), and returns `Req`'s `{:ok, %Req.Response{}}` untouched — no response parsing or error normalisation.
- The optional `headers` map (typed as `ExXendit.headers()`) is translated into Xendit headers by `parse_headers/2`:
  `:sub_account_id` → `for-user-id`, `:with_split_rule` → `with-split-rule`, `:idempotency_key` → `Idempotency-key`, `:x_api_version` → `x-api-version`, `:api_version` → `api-version`. A new Xendit header means adding a clause here and to the `@type headers` / `@typedoc`.
- `lib/ex_xendit/*.ex` — one module per Xendit product (Customer, CreditCard, EWallet, Payout, Subscription, Transaction, XenPlatform, ForeignExchange). Functions are thin: build the path string, pipe into `ExXendit.get/post/patch` with `params` (map body, or query params for GET; `nil` for none) and `headers \\ %{}`.
- Endpoint-specific required headers are set inside the product module, e.g. `ForeignExchange` uses `Map.put_new(headers, :api_version, "2025-06-06")` so callers can still override.

### Conventions for new endpoints

- `@moduledoc` links the Xendit docs section; each `@doc` lists `## Headers Parameters` / `## Body Parameters` with `*` marking required fields (copied from Xendit's docs).
- Every public function has an `@spec` returning `{:ok, Req.Response.t()}` (dialyzer runs).
- Record a CHANGELOG entry and bump `@version` in `mix.exs` for releases.

## Tests

Tests use ExVCR with the Finch adapter (`use ExVCR.Mock, adapter: ExVCR.Adapter.Finch`). Each test module sets its own cassette dir in `setup` (`test/cassettes/<product>/`; Transaction uses the root `test/cassettes/`) and wraps calls in `use_cassette "name"`. A missing cassette triggers a real API call with the keys in `config.secret.exs` and records the result — use a Xendit test-mode key. To record, run one test file with `XENDIT_RECORD=1`; without it the suite never reaches the network (strict mode, placeholder key). `test/test_helper.exs` filters the `authorization` header and scrubs cassettes after a recording, and `test/ex_xendit/cassette_secrets_test.exs` fails if a cassette holds a key.
