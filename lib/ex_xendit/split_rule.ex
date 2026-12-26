defmodule ExXendit.SplitRule do
  @moduledoc """
  xenPlatform split rules: how a payment is divided between the platform and
  its sub-accounts once it settles. Split rules replace transfers between
  accounts, which Xendit pauses on 1 February 2027.

  Docs: https://docs.xendit.co/apidocs/create-split-rule and
  https://docs.xendit.co/docs/split-payments

  ## Using a rule

  Create the rule once, store its id, and give it with every payment:

      ExXendit.PaymentRequest.create(params, idempotency_key,
        for_user_id: clinic_account_id,
        with_split_rule: split_rule_id
      )

  The payment is taken for the sub-account (`for_user_id`); when it settles,
  Xendit moves each route's share to its `destination_account_id` (the
  platform's business id for a platform fee) and reports each route with a
  `split.payment` webhook. A refund does not return the split.

  ## Fields

    * `:id` - the rule id (`splitru_...`)
    * `:name`, `:description`
    * `:routes` - a list of `t:route/0`
    * `:created`, `:updated`, `:metadata` - as sent by Xendit
    * `:raw` - the decoded body this struct was built from
  """

  alias ExXendit.Client
  alias ExXendit.Error
  alias ExXendit.Money
  alias ExXendit.Params

  @typedoc """
  One route of a rule.

    * `:flat_amount` - integer minor units (centavos for PHP), or `nil`
    * `:percent_bps` - the percentage in basis points (`525` is 5.25%), or `nil`
    * `:currency`, `:destination_account_id`, `:reference_id`
  """
  @type route :: %{
          flat_amount: integer() | nil,
          percent_bps: integer() | nil,
          currency: String.t() | nil,
          destination_account_id: String.t() | nil,
          reference_id: String.t() | nil
        }

  @type t :: %__MODULE__{
          id: String.t() | nil,
          name: String.t() | nil,
          description: String.t() | nil,
          routes: [route()],
          metadata: map() | nil,
          created: String.t() | nil,
          updated: String.t() | nil,
          raw: map()
        }

  defstruct [:id, :name, :description, :metadata, :created, :updated, routes: [], raw: %{}]

  @doc """
  Creates a split rule.

  ## Params

  A map with atom or string keys.

    * `:name`* - letters, digits and spaces only (Xendit refuses anything
      else, a hyphen or a percent sign included)
    * `:description` - the same characters
    * `:routes`* - a list of maps, each with
      * `:currency`* - for example `"PHP"`
      * `:destination_account_id`* - the business id of the platform or of a
        sub-account
      * `:reference_id`* - unique within the rule
      * either `:flat_amount` - integer minor units (`5_000` for PHP 50.00)
      * or `:percent_bps` - integer basis points, 1 to 9999 (`525` for
        5.25%). Xendit refuses a split of 100%

  No float is accepted for either amount.

  ## Examples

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
      #=> {:ok, %ExXendit.SplitRule{id: "splitru_...", routes: [%{percent_bps: 525, ...}]}}
  """
  @spec create(map(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def create(params, idempotency_key, opts \\ []) do
    with {:ok, body} <- Params.body(params, "amount"),
         {:ok, routes} <- routes_body(body["routes"]),
         {:ok, body} <-
           Client.post("/split_rules", Map.put(body, "routes", routes), idempotency_key, opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Reads a split rule (`GET /split_rules/:id`). Xendit does not document this
  endpoint; it answered in test mode on 26 Dec 2026.

  ## Examples

      ExXendit.SplitRule.get("splitru_d9e069f2-4da7-4562-93b7-ded87023d749")
      #=> {:ok, %ExXendit.SplitRule{name: "Platform fee 525 bps", ...}}
  """
  @spec get(String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def get(split_rule_id, opts \\ []) do
    with {:ok, id} <- Params.id(split_rule_id),
         {:ok, body} <- Client.get("/split_rules/#{id}", opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Builds the struct from a decoded Xendit split rule. It accepts any map and
  never raises.

  ## Examples

      iex> rule = ExXendit.SplitRule.from_map(%{
      ...>   "id" => "splitru_1",
      ...>   "name" => "Fees",
      ...>   "routes" => [
      ...>     %{"flat_amount" => 50, "currency" => "PHP", "destination_account_id" => "b-1", "reference_id" => "flat"},
      ...>     %{"percent_amount" => 5.25, "currency" => "PHP", "destination_account_id" => "b-1", "reference_id" => "pct"}
      ...>   ]
      ...> })
      iex> Enum.map(rule.routes, &{&1.reference_id, &1.flat_amount, &1.percent_bps})
      [{"flat", 5000, nil}, {"pct", nil, 525}]
  """
  @spec from_map(map()) :: t()
  def from_map(%{} = map) do
    %__MODULE__{
      id: Params.string(map["id"]),
      name: Params.string(map["name"]),
      description: Params.string(map["description"]),
      routes: for(%{} = route <- List.wrap(map["routes"]), do: route(route)),
      metadata: if(is_map(map["metadata"]), do: map["metadata"]),
      created: Params.string(map["created_at"]) || Params.string(map["created"]),
      updated: Params.string(map["updated_at"]) || Params.string(map["updated"]),
      raw: map
    }
  end

  defp route(route) do
    currency = Params.string(route["currency"])

    %{
      flat_amount: Money.to_minor(route["flat_amount"], currency),
      # A percentage has two decimal places, like a currency with exponent 2.
      percent_bps: Money.to_minor(route["percent_amount"], "PERCENT"),
      currency: currency,
      destination_account_id: Params.string(route["destination_account_id"]),
      reference_id: Params.string(route["reference_id"])
    }
  end

  defp routes_body([_ | _] = routes) do
    routes
    |> Enum.reduce_while([], fn route, done ->
      case route_body(route) do
        {:ok, route} -> {:cont, [route | done]}
        :error -> {:halt, :error}
      end
    end)
    |> case do
      :error -> invalid_routes()
      routes -> {:ok, Enum.reverse(routes)}
    end
  end

  defp routes_body(_routes), do: invalid_routes()

  defp invalid_routes do
    {:error,
     Error.new(
       :validation,
       "INVALID_ROUTES",
       "routes must be a list of maps with a currency and either flat_amount " <>
         "(integer minor units) or percent_bps (integer, 1 to 9999)"
     )}
  end

  defp route_body(%{} = route) when not is_struct(route) do
    route = Map.new(route, fn {key, value} -> {to_string(key), value} end)
    {flat, route} = Map.pop(route, "flat_amount")
    {bps, route} = Map.pop(route, "percent_bps")
    currency = route["currency"]

    cond do
      !is_binary(currency) ->
        :error

      is_integer(flat) and flat > 0 and is_nil(bps) ->
        {:ok, Map.put(route, "flat_amount", Money.to_major(flat, currency))}

      is_integer(bps) and bps in 1..9999 and is_nil(flat) ->
        {:ok, Map.put(route, "percent_amount", Money.to_major(bps, "PERCENT"))}

      true ->
        :error
    end
  end

  defp route_body(_route), do: :error
end
