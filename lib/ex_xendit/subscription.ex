defmodule ExXendit.Subscription do
  @moduledoc """
  Recurring plans and their cycles on Xendit's current Subscriptions API
  (`api-version: 2026-01-01`).

  Docs: https://docs.xendit.co/apidocs/create-recurring-plan

  Every function here sends `api-version: 2026-01-01` unless you pass another
  `:api_version`. The legacy version (`2022-04-10`, payment methods `pm-...`)
  is not supported by this library; plans created with it stay with
  `ex_xendit` 0.1.x.

  ## Two ways to start a plan

    * The customer has a saved card (an active `ExXendit.PaymentToken` in the
      plan's currency): call `create/3` with `:payment_tokens`.
    * The customer has no saved card: create an `ExXendit.Session` with
      `session_type: "SUBSCRIPTION"` and a `:subscription` schedule. Xendit
      saves the card and creates the plan when the customer is done; the
      session then holds `recurring_plan_id`.

  A token Xendit does not know is refused with HTTP 404 `DATA_NOT_FOUND`
  (`kind: :not_found`), not with the documented 400 `INVALID_PAYMENT_TOKEN_ID`.

  Xendit answers `create/3` with HTTP 202 and documents that the plan is
  confirmed by the `recurring.plan.activated` webhook (see
  `ExXendit.Webhook`). With an active card token, test mode answered `:active`
  at once.

  ## Fields

    * `:id` - the plan id (`repl_...`)
    * `:reference_id`, `:customer_id`
    * `:status` - `:active`, `:inactive`, `:pending`, `:requires_action`;
      `:unknown` for anything else
    * `:amount` - integer minor units; `:currency`; `:country`
    * `:schedule` - Xendit's schedule as sent (`"interval"`,
      `"interval_count"`, `"anchor_date"`, `"total_recurrence"`, retries)
    * `:payment_tokens` - a list of `%{payment_token_id: "pt-...", rank: 1}`
    * `:payment_session_id` - set when the plan came from a session
    * `:immediate_payment`, `:failed_cycle_action` (`"RESUME"` or `"STOP"`)
    * `:recurring_cycle_count`, `:failure_code`
    * `:description`, `:metadata`, `:created`, `:updated`
    * `:raw` - the decoded body this struct was built from
  """

  alias ExXendit.Client
  alias ExXendit.Error
  alias ExXendit.Money
  alias ExXendit.Params
  alias ExXendit.Subscription.Cycle

  @api_version "2026-01-01"

  @type status :: :active | :inactive | :pending | :requires_action | :unknown

  @type t :: %__MODULE__{
          id: String.t() | nil,
          reference_id: String.t() | nil,
          customer_id: String.t() | nil,
          status: status(),
          amount: integer() | nil,
          currency: String.t() | nil,
          country: String.t() | nil,
          schedule: map() | nil,
          payment_tokens: [%{payment_token_id: String.t() | nil, rank: integer() | nil}],
          payment_session_id: String.t() | nil,
          immediate_payment: boolean() | nil,
          failed_cycle_action: String.t() | nil,
          recurring_cycle_count: integer() | nil,
          failure_code: String.t() | nil,
          description: String.t() | nil,
          metadata: map() | nil,
          created: String.t() | nil,
          updated: String.t() | nil,
          raw: map()
        }

  defstruct [
    :id,
    :reference_id,
    :customer_id,
    :amount,
    :currency,
    :country,
    :schedule,
    :payment_session_id,
    :immediate_payment,
    :failed_cycle_action,
    :recurring_cycle_count,
    :failure_code,
    :description,
    :metadata,
    :created,
    :updated,
    status: :unknown,
    payment_tokens: [],
    raw: %{}
  ]

  @statuses %{
    "ACTIVE" => :active,
    "INACTIVE" => :inactive,
    "PENDING" => :pending,
    "REQUIRES_ACTION" => :requires_action
  }

  @doc """
  Creates a recurring plan that charges a saved card.

  ## Params

  A map with atom or string keys, sent to Xendit as it is except for the
  amounts.

    * `:reference_id`*
    * `:customer_id`* - a Xendit customer (`cust-...`)
    * `:currency`*
    * `:amount`* - integer minor units, charged each cycle
    * `:schedule`* - `%{interval: "MONTH", interval_count: 1, anchor_date:
      "2027-01-01T00:00:00Z"}`; optional `:total_recurrence`,
      `:retry_interval` (`"DAY"`), `:retry_interval_count`, `:total_retry`,
      `:failed_attempt_notifications`
    * `:payment_tokens`* - up to five: `[%{payment_token_id: "pt-...", rank: 1}]`
    * `:immediate_payment` - `true` charges the first cycle now
    * `:failed_cycle_action` - `"RESUME"` (default) or `"STOP"`
    * `:notification_channels`, `:locale`, `:description`, `:metadata`
    * `:items` - each with `:net_unit_amount` in integer minor units

  ## Examples

      ExXendit.Subscription.create(
        %{
          reference_id: "clinic-1001-network",
          customer_id: "cust-b98d6f63-d240-44ec-9bd5-aa42954c4f48",
          currency: "PHP",
          amount: 499_900,
          schedule: %{interval: "MONTH", interval_count: 1, anchor_date: "2027-01-01T00:00:00Z"},
          payment_tokens: [%{payment_token_id: "pt-f8429206-f3ea-49f0-abb4-eaa89064056e", rank: 1}],
          failed_cycle_action: "STOP"
        },
        "clinic-1001-network-plan-1"
      )
      #=> {:ok, %ExXendit.Subscription{id: "repl_...", status: :pending, amount: 499_900, ...}}
  """
  @spec create(map(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def create(params, idempotency_key, opts \\ []) do
    with {:ok, body} <- Params.body(params, "amount", amount_required: true),
         {:ok, body} <- Client.post("/recurring/plans", body, idempotency_key, version(opts)) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Reads a plan (`repl_...`).

  ## Examples

      ExXendit.Subscription.get("repl_4e66b458-00b7-4ddd-9859-cce153dda097")
      #=> {:ok, %ExXendit.Subscription{status: :active, ...}}
  """
  @spec get(String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def get(plan_id, opts \\ []) do
    with {:ok, id} <- Params.id(plan_id),
         {:ok, body} <- Client.get("/recurring/plans/#{id}", version(opts)) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Updates a plan. Xendit accepts `:amount`, `:schedule`, `:payment_tokens`,
  `:description`, `:metadata`, `:items`, `:locale`, `:notification_channels`
  and `:payment_link_for_failed_attempt`; the status cannot be changed here.

  To change the amount, give `:currency` with it (the plan's currency): the
  library needs it to convert minor units, and does not send it.

  ## Examples

      ExXendit.Subscription.update(
        "repl_4e66b458-00b7-4ddd-9859-cce153dda097",
        %{amount: 599_900, currency: "PHP"},
        "clinic-1001-network-price-2"
      )
      #=> {:ok, %ExXendit.Subscription{amount: 599_900, ...}}
  """
  @spec update(String.t(), map(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def update(plan_id, params, idempotency_key, opts \\ []) do
    with {:ok, id} <- Params.id(plan_id),
         {:ok, body} <- Params.body(params, "amount", drop_currency: true),
         {:ok, body} <-
           Client.patch("/recurring/plans/#{id}", body, idempotency_key, version(opts)) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Deactivates a plan: no further cycles are charged.

  ## Examples

      ExXendit.Subscription.deactivate("repl_4e66b458-00b7-4ddd-9859-cce153dda097", "clinic-1001-cancel")
      #=> {:ok, %ExXendit.Subscription{status: :inactive, ...}}
  """
  @spec deactivate(String.t(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def deactivate(plan_id, idempotency_key, opts \\ []) do
    with {:ok, id} <- Params.id(plan_id),
         {:ok, body} <-
           Client.post("/recurring/plans/#{id}/deactivate", nil, idempotency_key, version(opts)) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Lists the cycles of a plan. Xendit documents paging with `params: [limit:
  10, after_id: "recy_..."]` (also `:before_id`; `limit` 1 to 100, default 10)
  and a `has_more` flag. In test mode on 26 Dec 2026 the answer had no
  `has_more` but `next_token` and `prev_token`; both are returned, and
  `:has_more` is true when either the flag or a next token says so.

  ## Examples

      ExXendit.Subscription.list_cycles("repl_4e66b458-00b7-4ddd-9859-cce153dda097", params: [limit: 5])
      #=> {:ok, %{cycles: [%ExXendit.Subscription.Cycle{}, ...], has_more: false,
      #=>        next_token: nil, prev_token: nil}}
  """
  @spec list_cycles(String.t(), Client.opts()) ::
          {:ok,
           %{
             cycles: [Cycle.t()],
             has_more: boolean(),
             next_token: String.t() | nil,
             prev_token: String.t() | nil
           }}
          | {:error, Error.t()}
  def list_cycles(plan_id, opts \\ []) do
    with {:ok, id} <- Params.id(plan_id),
         {:ok, body} <- Client.get("/recurring/plans/#{id}/cycles", version(opts)) do
      cycles = for %{} = cycle <- List.wrap(body["data"]), do: Cycle.from_map(cycle)
      next_token = Params.string(body["next_token"])

      {:ok,
       %{
         cycles: cycles,
         has_more: body["has_more"] == true or next_token != nil,
         next_token: next_token,
         prev_token: Params.string(body["prev_token"])
       }}
    end
  end

  @doc """
  Reads one cycle (`recy_...`) of a plan.

  ## Examples

      ExXendit.Subscription.get_cycle("repl_4e66...", "recy_7a10...")
      #=> {:ok, %ExXendit.Subscription.Cycle{status: :scheduled, cycle_number: 2, ...}}
  """
  @spec get_cycle(String.t(), String.t(), Client.opts()) :: {:ok, Cycle.t()} | {:error, Error.t()}
  def get_cycle(plan_id, cycle_id, opts \\ []) do
    with {:ok, path} <- cycle_path(plan_id, cycle_id),
         {:ok, body} <- Client.get(path, version(opts)) do
      {:ok, Cycle.from_map(body)}
    end
  end

  @doc """
  Updates a cycle that is still `:scheduled`: `:scheduled_timestamp`,
  `:amount` with `:currency`, `:metadata`.

  ## Examples

      ExXendit.Subscription.update_cycle(
        "repl_4e66...",
        "recy_7a10...",
        %{amount: 250_000, currency: "PHP"},
        "clinic-1001-cycle-2-discount"
      )
      #=> {:ok, %ExXendit.Subscription.Cycle{amount: 250_000, ...}}
  """
  @spec update_cycle(String.t(), String.t(), map(), String.t(), Client.opts()) ::
          {:ok, Cycle.t()} | {:error, Error.t()}
  def update_cycle(plan_id, cycle_id, params, idempotency_key, opts \\ []) do
    with {:ok, path} <- cycle_path(plan_id, cycle_id),
         {:ok, body} <- Params.body(params, "amount"),
         {:ok, body} <- Client.patch(path, body, idempotency_key, version(opts)) do
      {:ok, Cycle.from_map(body)}
    end
  end

  @doc """
  Cancels a cycle that is still `:scheduled`; the plan goes on with the next
  one.

  ## Examples

      ExXendit.Subscription.cancel_cycle("repl_4e66...", "recy_7a10...", "clinic-1001-skip-cycle-2")
      #=> {:ok, %ExXendit.Subscription.Cycle{status: :canceled, ...}}
  """
  @spec cancel_cycle(String.t(), String.t(), String.t(), Client.opts()) ::
          {:ok, Cycle.t()} | {:error, Error.t()}
  def cancel_cycle(plan_id, cycle_id, idempotency_key, opts \\ []),
    do: cycle_action(plan_id, cycle_id, "cancel", nil, idempotency_key, opts)

  @doc """
  Charges a cycle now instead of waiting for its scheduled time or its next
  retry. A failed forced attempt is reported by the
  `recurring.cycle.force_attempt_failed` webhook.

  ## Examples

      ExXendit.Subscription.force_attempt_cycle("repl_4e66...", "recy_7a10...", "clinic-1001-cycle-2-retry-now")
      #=> {:ok, %ExXendit.Subscription.Cycle{forced_attempt_count: 1, ...}}
  """
  @spec force_attempt_cycle(String.t(), String.t(), String.t(), Client.opts()) ::
          {:ok, Cycle.t()} | {:error, Error.t()}
  def force_attempt_cycle(plan_id, cycle_id, idempotency_key, opts \\ []),
    do: cycle_action(plan_id, cycle_id, "force_attempt", nil, idempotency_key, opts)

  @doc """
  Test mode only: makes Xendit run a `:scheduled` cycle now with the given
  amount (integer minor units) in the given currency. The answer is
  `:pending`; a few seconds later the cycle is `:succeeded` and its attempt
  holds the `payment_id`. Read it again or wait for the webhook.

  ## Examples

      ExXendit.Subscription.simulate_cycle("repl_4e66...", "recy_7a10...", 499_900, "PHP", "simulate-cycle-2")
      #=> {:ok, %ExXendit.Subscription.Cycle{status: :pending, attempt_count: 1, ...}}
  """
  @spec simulate_cycle(String.t(), String.t(), integer(), String.t(), String.t(), Client.opts()) ::
          {:ok, Cycle.t()} | {:error, Error.t()}
  def simulate_cycle(plan_id, cycle_id, amount, currency, idempotency_key, opts \\ []) do
    with {:ok, body} <-
           Params.body(%{amount: amount, currency: currency}, "amount",
             amount_required: true,
             drop_currency: true
           ) do
      cycle_action(plan_id, cycle_id, "simulate", body, idempotency_key, opts)
    end
  end

  @doc """
  Builds the struct from a decoded Xendit plan. It accepts any map and never
  raises.

  ## Examples

      iex> plan = ExXendit.Subscription.from_map(%{
      ...>   "id" => "repl_1", "status" => "ACTIVE", "amount" => 4999, "currency" => "PHP",
      ...>   "payment_tokens" => [%{"payment_token_id" => "pt-1", "rank" => 1}],
      ...>   "schedule" => %{"interval" => "MONTH", "interval_count" => 1}
      ...> })
      iex> {plan.status, plan.amount, plan.payment_tokens, plan.schedule["interval"]}
      {:active, 499900, [%{payment_token_id: "pt-1", rank: 1}], "MONTH"}
  """
  @spec from_map(map()) :: t()
  def from_map(%{} = map) do
    currency = Params.string(map["currency"])

    %__MODULE__{
      id: Params.string(map["id"]),
      reference_id: Params.string(map["reference_id"]),
      customer_id: Params.string(map["customer_id"]),
      status: Map.get(@statuses, map["status"], :unknown),
      amount: Money.to_minor(map["amount"], currency),
      currency: currency,
      country: Params.string(map["country"]),
      schedule: if(is_map(map["schedule"]), do: map["schedule"]),
      payment_tokens:
        for %{} = token <- List.wrap(map["payment_tokens"]) do
          %{
            payment_token_id: Params.string(token["payment_token_id"]),
            rank: if(is_integer(token["rank"]), do: token["rank"])
          }
        end,
      payment_session_id: Params.string(map["payment_session_id"]),
      immediate_payment: if(is_boolean(map["immediate_payment"]), do: map["immediate_payment"]),
      failed_cycle_action: Params.string(map["failed_cycle_action"]),
      recurring_cycle_count:
        if(is_integer(map["recurring_cycle_count"]), do: map["recurring_cycle_count"]),
      failure_code: Params.string(map["failure_code"]),
      description: Params.string(map["description"]),
      metadata: if(is_map(map["metadata"]), do: map["metadata"]),
      created: Params.string(map["created"]),
      updated: Params.string(map["updated"]),
      raw: map
    }
  end

  defp cycle_action(plan_id, cycle_id, action, body, idempotency_key, opts) do
    with {:ok, path} <- cycle_path(plan_id, cycle_id),
         {:ok, body} <- Client.post("#{path}/#{action}", body, idempotency_key, version(opts)) do
      {:ok, Cycle.from_map(body)}
    end
  end

  defp cycle_path(plan_id, cycle_id) do
    with {:ok, plan} <- Params.id(plan_id),
         {:ok, cycle} <- Params.id(cycle_id) do
      {:ok, "/recurring/plans/#{plan}/cycles/#{cycle}"}
    end
  end

  defp version(opts), do: Keyword.put_new(opts, :api_version, @api_version)
end
