defmodule ExXendit.Session do
  @moduledoc """
  Payment Sessions: the way to take a card payment, save a card, or start a
  subscription without a card number ever reaching your server.

  Docs: https://docs.xendit.co/apidocs/create-session

  The customer enters the card on Xendit's side, either on Xendit's hosted
  page (`mode: "PAYMENT_LINK"`, send them to `payment_link_url`) or in Xendit
  Components inside your page (`mode: "COMPONENTS"`, give
  `components_sdk_key` to the Components SDK in the browser). 3DS is handled
  there. This library refuses any request that carries a card number
  (`CARD_DATA_NOT_ALLOWED`).

  ## Session types

    * `"PAY"` - one payment. With `allow_save_payment_method: "OPTIONAL"` or
      `"FORCED"` the card is saved too
    * `"SAVE"` - save a card without a payment; `amount` must be `0`
    * `"SUBSCRIPTION"` - save a card and create a recurring plan from the
      `:subscription` schedule (see `ExXendit.Subscription`)

  When the customer is done, Xendit sends `payment_session.completed` (see
  `ExXendit.Webhook`); the session then holds `payment_id`,
  `payment_token_id` (the saved card, see `ExXendit.PaymentToken`) and
  `recurring_plan_id` as they apply. Xendit documents that a session expires
  after 30 minutes unless `expires_at` says otherwise; in test mode on
  26 Dec 2026 a session got 24 hours. Read `expires_at` instead of assuming.

  ## Fields

    * `:id` - the session id (`ps-...`)
    * `:reference_id`
    * `:status` - `:active`, `:completed`, `:expired`, `:canceled`; `:unknown`
      for a status this library does not know
    * `:session_type`, `:mode`
    * `:amount` - integer minor units; `:currency`; `:country`
    * `:payment_link_url` - for `PAYMENT_LINK` mode
    * `:components_sdk_key` - for `COMPONENTS` mode
    * `:payment_id`, `:payment_request_id`, `:payment_token_id`,
      `:recurring_plan_id` - set when the session completed
    * `:customer_id`, `:expires_at`, `:business_id`, `:description`,
      `:metadata`, `:created`, `:updated` - as sent by Xendit
    * `:raw` - the decoded body this struct was built from
  """

  alias ExXendit.Client
  alias ExXendit.Error
  alias ExXendit.Money
  alias ExXendit.Params

  @type status :: :active | :completed | :expired | :canceled | :unknown

  @type t :: %__MODULE__{
          id: String.t() | nil,
          reference_id: String.t() | nil,
          status: status(),
          session_type: String.t() | nil,
          mode: String.t() | nil,
          amount: integer() | nil,
          currency: String.t() | nil,
          country: String.t() | nil,
          payment_link_url: String.t() | nil,
          components_sdk_key: String.t() | nil,
          payment_id: String.t() | nil,
          payment_request_id: String.t() | nil,
          payment_token_id: String.t() | nil,
          recurring_plan_id: String.t() | nil,
          customer_id: String.t() | nil,
          expires_at: String.t() | nil,
          business_id: String.t() | nil,
          description: String.t() | nil,
          metadata: map() | nil,
          created: String.t() | nil,
          updated: String.t() | nil,
          raw: map()
        }

  defstruct [
    :id,
    :reference_id,
    :session_type,
    :mode,
    :amount,
    :currency,
    :country,
    :payment_link_url,
    :components_sdk_key,
    :payment_id,
    :payment_request_id,
    :payment_token_id,
    :recurring_plan_id,
    :customer_id,
    :expires_at,
    :business_id,
    :description,
    :metadata,
    :created,
    :updated,
    status: :unknown,
    raw: %{}
  ]

  @statuses %{
    "ACTIVE" => :active,
    "COMPLETED" => :completed,
    "EXPIRED" => :expired,
    "CANCELED" => :canceled
  }

  @doc """
  Creates a session.

  ## Params

  A map with atom or string keys, sent to Xendit as it is except for the
  amounts.

    * `:reference_id`* - 1 to 64 characters
    * `:session_type`* - `"PAY"`, `"SAVE"` or `"SUBSCRIPTION"`
    * `:mode`* - `"PAYMENT_LINK"` or `"COMPONENTS"`
    * `:currency`*, `:country`* - `"PHP"`, `"PH"`
    * `:amount`* - integer minor units (`0` for `"SAVE"`)
    * `:customer_id` or `:customer`
    * `:allowed_payment_channels` - for example `["CARDS"]`
    * `:allow_save_payment_method` - `"DISABLED"`, `"OPTIONAL"`, `"FORCED"`
    * `:capture_method`, `:locale`, `:description`, `:metadata`, `:expires_at`
    * `:items` - each with `:net_unit_amount` in integer minor units
    * `:success_return_url`, `:cancel_return_url` - for `PAYMENT_LINK`
    * `:components_configuration` - for `COMPONENTS`:
      `%{origins: ["https://app.example.com"], return_url: "https://..."}`
    * `:subscription` - for `"SUBSCRIPTION"`: `%{schedule: %{interval: "MONTH",
      interval_count: 1, ...}, failed_cycle_action: "STOP"}`

  ## Examples

      ExXendit.Session.create(
        %{
          reference_id: "order-1001",
          session_type: "PAY",
          mode: "PAYMENT_LINK",
          currency: "PHP",
          country: "PH",
          amount: 125_000,
          customer_id: "cust-b98d6f63-d240-44ec-9bd5-aa42954c4f48",
          allowed_payment_channels: ["CARDS"],
          allow_save_payment_method: "OPTIONAL",
          success_return_url: "https://example.com/pay/success",
          cancel_return_url: "https://example.com/pay/cancel"
        },
        "order-1001-session-1"
      )
      #=> {:ok, %ExXendit.Session{id: "ps-661f87c614802d6c402cd82d", status: :active,
      #=>        payment_link_url: "https://xen.to/...", amount: 125_000, ...}}
  """
  @spec create(map(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def create(params, idempotency_key, opts \\ []) do
    with {:ok, body} <- Params.body(params, "amount"),
         {:ok, body} <- Client.post("/sessions", body, idempotency_key, opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Reads a session (`ps-...`).

  ## Examples

      ExXendit.Session.get("ps-661f87c614802d6c402cd82d")
      #=> {:ok, %ExXendit.Session{status: :completed, payment_id: "py-...", payment_token_id: "pt-..."}}
  """
  @spec get(String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def get(session_id, opts \\ []) do
    with {:ok, id} <- Params.id(session_id),
         {:ok, body} <- Client.get("/sessions/#{id}", opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Cancels an active session; its hosted page stops working.

  ## Examples

      ExXendit.Session.cancel("ps-661f87c614802d6c402cd82d", "order-1001-session-1-cancel")
      #=> {:ok, %ExXendit.Session{status: :canceled, ...}}
  """
  @spec cancel(String.t(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def cancel(session_id, idempotency_key, opts \\ []) do
    with {:ok, id} <- Params.id(session_id),
         {:ok, body} <- Client.post("/sessions/#{id}/cancel", nil, idempotency_key, opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Builds the struct from a decoded Xendit session. It accepts any map and
  never raises.

  ## Examples

      iex> session = ExXendit.Session.from_map(%{
      ...>   "payment_session_id" => "ps-661f87c614802d6c402cd82d",
      ...>   "status" => "ACTIVE",
      ...>   "amount" => 1250,
      ...>   "currency" => "PHP",
      ...>   "payment_link_url" => "https://xen.to/abc"
      ...> })
      iex> {session.id, session.status, session.amount, session.payment_link_url}
      {"ps-661f87c614802d6c402cd82d", :active, 125000, "https://xen.to/abc"}
  """
  @spec from_map(map()) :: t()
  def from_map(%{} = map) do
    currency = Params.string(map["currency"])

    %__MODULE__{
      id: Params.string(map["payment_session_id"]),
      reference_id: Params.string(map["reference_id"]),
      status: Map.get(@statuses, map["status"], :unknown),
      session_type: Params.string(map["session_type"]),
      mode: Params.string(map["mode"]),
      amount: Money.to_minor(map["amount"], currency),
      currency: currency,
      country: Params.string(map["country"]),
      payment_link_url: Params.string(map["payment_link_url"]),
      components_sdk_key: Params.string(map["components_sdk_key"]),
      payment_id: Params.string(map["payment_id"]),
      payment_request_id:
        Params.string(map["payment_request_id"]) ||
          Params.string(map["latest_payment_request_id"]),
      payment_token_id:
        Params.string(map["payment_token_id"]) || Params.string(map["latest_payment_token_id"]),
      recurring_plan_id: Params.string(map["recurring_plan_id"]),
      customer_id: Params.string(map["customer_id"]),
      expires_at: Params.string(map["expires_at"]),
      business_id: Params.string(map["business_id"]),
      description: Params.string(map["description"]),
      metadata: if(is_map(map["metadata"]), do: map["metadata"]),
      created: Params.string(map["created"]),
      updated: Params.string(map["updated"]),
      raw: map
    }
  end
end
