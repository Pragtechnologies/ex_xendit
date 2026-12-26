defmodule ExXendit.Payment do
  @moduledoc """
  Payments of Xendit's Payments API v3, and the one struct this library
  returns for a payment.

  Xendit has two objects: a payment request (`pr-...`, what you create, with
  the actions for the customer) and a payment (`py-...`, one attempt to pay
  it, which is what you refund). Both are returned as `%ExXendit.Payment{}`;
  `:object` says which one it is.

  Docs: https://docs.xendit.co/apidocs/get-payment

  ## Fields

    * `:object` - `:payment_request` or `:payment`
    * `:id` - the id of this object (`pr-...` or `py-...`)
    * `:payment_request_id` - the `pr-...` id
    * `:payment_id` - the `py-...` id: of the payment itself, or the latest
      payment of a payment request (`nil` until there is one). Refund this id
    * `:reference_id` - your reference
    * `:status` - see `t:status/0`
    * `:amount` - the requested amount, integer minor units (centavos for PHP)
    * `:captured_amount` - the sum of the captures of a payment, minor units;
      `nil` on a payment request
    * `:currency` - ISO 4217 code
    * `:channel_code` - for example `"GCASH"` or `"PAYMAYA"`
    * `:actions` - what the customer has to do: a list of
      `%{type: "REDIRECT_CUSTOMER", descriptor: "WEB_URL", value: "https://..."}`
    * `:failure_code` - Xendit's failure code, or `nil`
    * `:country`, `:type`, `:capture_method`, `:customer_id`, `:business_id`,
      `:description`, `:metadata`, `:created`, `:updated` - as sent by Xendit
    * `:raw` - the decoded body this struct was built from
  """

  alias ExXendit.Client
  alias ExXendit.Error
  alias ExXendit.Money
  alias ExXendit.Params

  @typedoc """
  The status of a payment request or payment.

  Payment requests: `:accepting_payments`, `:requires_action`, `:authorized`,
  `:canceled`, `:expired`, `:succeeded`, `:failed`. Payments also: `:pending`.
  A status this library does not know is `:unknown` (read `raw["status"]`).
  """
  @type status ::
          :accepting_payments
          | :requires_action
          | :authorized
          | :pending
          | :succeeded
          | :failed
          | :canceled
          | :expired
          | :unknown

  @type action :: %{type: String.t() | nil, descriptor: String.t() | nil, value: String.t() | nil}

  @type t :: %__MODULE__{
          object: :payment_request | :payment,
          id: String.t() | nil,
          payment_request_id: String.t() | nil,
          payment_id: String.t() | nil,
          reference_id: String.t() | nil,
          status: status(),
          amount: integer() | nil,
          captured_amount: integer() | nil,
          currency: String.t() | nil,
          channel_code: String.t() | nil,
          actions: [action()],
          failure_code: String.t() | nil,
          country: String.t() | nil,
          type: String.t() | nil,
          capture_method: String.t() | nil,
          customer_id: String.t() | nil,
          business_id: String.t() | nil,
          description: String.t() | nil,
          metadata: map() | nil,
          created: String.t() | nil,
          updated: String.t() | nil,
          raw: map()
        }

  defstruct [
    :object,
    :id,
    :payment_request_id,
    :payment_id,
    :reference_id,
    :amount,
    :captured_amount,
    :currency,
    :channel_code,
    :failure_code,
    :country,
    :type,
    :capture_method,
    :customer_id,
    :business_id,
    :description,
    :metadata,
    :created,
    :updated,
    status: :unknown,
    actions: [],
    raw: %{}
  ]

  @statuses %{
    "ACCEPTING_PAYMENTS" => :accepting_payments,
    "REQUIRES_ACTION" => :requires_action,
    "AUTHORIZED" => :authorized,
    "PENDING" => :pending,
    "SUCCEEDED" => :succeeded,
    "FAILED" => :failed,
    "CANCELED" => :canceled,
    "EXPIRED" => :expired
  }

  @doc """
  Reads a payment (`py-...`).

  ## Examples

      ExXendit.Payment.get("py-1402feb0-bb79-47ae-9d1e-e69394d3949c", secret_key: cell_key)
      #=> {:ok, %ExXendit.Payment{object: :payment, status: :succeeded, amount: 125_000,
      #=>        currency: "PHP", channel_code: "GCASH", ...}}

      ExXendit.Payment.get("py-00000000-0000-0000-0000-000000000000")
      #=> {:error, %ExXendit.Error{kind: :not_found, code: "DATA_NOT_FOUND", status: 404}}
  """
  @spec get(String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def get(payment_id, opts \\ []) do
    with {:ok, id} <- Params.id(payment_id),
         {:ok, body} <- Client.get("/v3/payments/#{id}", opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Captures an authorized payment (payment requests created with
  `capture_method: "MANUAL"`). GCash and Maya do not support this; it is here
  for cards.

  `params` holds `:amount` (integer minor units) and `:currency`.

  ## Examples

      ExXendit.Payment.capture(
        "py-1402feb0-bb79-47ae-9d1e-e69394d3949c",
        %{amount: 125_000, currency: "PHP"},
        "capture-order-1001"
      )
      #=> {:ok, %ExXendit.Payment{status: :succeeded, captured_amount: 125_000, ...}}
  """
  @spec capture(String.t(), map(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def capture(payment_id, params, idempotency_key, opts \\ []) do
    with {:ok, id} <- Params.id(payment_id),
         {:ok, body} <-
           Params.body(params, "capture_amount", amount_required: true, drop_currency: true),
         {:ok, body} <- Client.post("/v3/payments/#{id}/capture", body, idempotency_key, opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Cancels a payment in status `:authorized`.

  ## Examples

      ExXendit.Payment.cancel("py-1402feb0-bb79-47ae-9d1e-e69394d3949c", "void-order-1001")
      #=> {:ok, %ExXendit.Payment{status: :canceled, ...}}
  """
  @spec cancel(String.t(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def cancel(payment_id, idempotency_key, opts \\ []) do
    with {:ok, id} <- Params.id(payment_id),
         {:ok, body} <- Client.post("/v3/payments/#{id}/cancel", nil, idempotency_key, opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  The URL to send the customer to, or `nil`. Looks for a `REDIRECT_CUSTOMER`
  action with the given descriptor (`"WEB_URL"` by default, `"DEEPLINK_URL"`
  for a mobile app).

  ## Examples

      iex> payment = ExXendit.Payment.from_map(%{
      ...>   "payment_request_id" => "pr-1",
      ...>   "actions" => [
      ...>     %{"type" => "REDIRECT_CUSTOMER", "descriptor" => "WEB_URL", "value" => "https://pay.example.com/1"}
      ...>   ]
      ...> })
      iex> ExXendit.Payment.redirect_url(payment)
      "https://pay.example.com/1"
      iex> ExXendit.Payment.redirect_url(payment, "DEEPLINK_URL")
      nil
  """
  @spec redirect_url(t(), String.t()) :: String.t() | nil
  def redirect_url(%__MODULE__{actions: actions}, descriptor \\ "WEB_URL") do
    Enum.find_value(actions, fn action ->
      if action.type == "REDIRECT_CUSTOMER" and action.descriptor == descriptor, do: action.value
    end)
  end

  @doc """
  Builds the struct from a decoded Xendit payment request or payment. It
  accepts any map and never raises: what cannot be read becomes `nil`.

  ## Examples

      iex> payment = ExXendit.Payment.from_map(%{
      ...>   "payment_id" => "py-1",
      ...>   "payment_request_id" => "pr-1",
      ...>   "status" => "SUCCEEDED",
      ...>   "request_amount" => 1250.5,
      ...>   "currency" => "PHP",
      ...>   "captures" => [%{"capture_amount" => 1250.5}]
      ...> })
      iex> {payment.object, payment.id, payment.status, payment.amount, payment.captured_amount}
      {:payment, "py-1", :succeeded, 125050, 125050}
  """
  @spec from_map(map()) :: t()
  def from_map(%{} = map) do
    currency = Params.string(map["currency"])
    payment? = is_binary(map["payment_id"])

    %__MODULE__{
      object: if(payment?, do: :payment, else: :payment_request),
      id: Params.string(if(payment?, do: map["payment_id"], else: map["payment_request_id"])),
      payment_request_id: Params.string(map["payment_request_id"]),
      payment_id:
        Params.string(if(payment?, do: map["payment_id"], else: map["latest_payment_id"])),
      reference_id: Params.string(map["reference_id"]),
      status: Map.get(@statuses, map["status"], :unknown),
      amount: Money.to_minor(map["request_amount"], currency),
      captured_amount: if(payment?, do: captured(map["captures"], currency)),
      currency: currency,
      channel_code: Params.string(map["channel_code"]),
      actions: actions(map["actions"]),
      failure_code: Params.string(map["failure_code"]),
      country: Params.string(map["country"]),
      type: Params.string(map["type"]),
      capture_method: Params.string(map["capture_method"]),
      customer_id: Params.string(map["customer_id"]),
      business_id: Params.string(map["business_id"]),
      description: Params.string(map["description"]),
      metadata: if(is_map(map["metadata"]), do: map["metadata"]),
      created: Params.string(map["created"]),
      updated: Params.string(map["updated"]),
      raw: map
    }
  end

  defp captured(captures, currency) when is_list(captures) and is_binary(currency) do
    captures
    |> Enum.map(fn
      %{"capture_amount" => amount} -> Money.to_minor(amount, currency) || 0
      _other -> 0
    end)
    |> Enum.sum()
  end

  defp captured(_captures, _currency), do: nil

  defp actions(actions) when is_list(actions) do
    for %{} = action <- actions do
      %{
        type: Params.string(action["type"]),
        descriptor: Params.string(action["descriptor"]),
        value: Params.string(action["value"])
      }
    end
  end

  defp actions(_actions), do: []
end
