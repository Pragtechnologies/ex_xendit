defmodule ExXendit.Refund do
  @moduledoc """
  Refunds of Xendit's Payments API v3 (`/v3/refunds`), and the struct this
  library returns for a refund.

  Docs: https://docs.xendit.co/apidocs/create-a-refund

  ## Fields

    * `:id` - the refund id (`rfd-...`)
    * `:reference_id` - your reference
    * `:payment_id` - the refunded payment
    * `:status` - `:pending`, `:succeeded` or `:failed`; `:unknown` for a
      status this library does not know (read `raw["status"]`)
    * `:amount` - integer minor units (centavos for PHP)
    * `:currency` - ISO 4217 code
    * `:channel_code`, `:reason`, `:failure_code`, `:business_id`,
      `:metadata`, `:created`, `:updated` - as sent by Xendit
    * `:raw` - the decoded body this struct was built from
  """

  alias ExXendit.Client
  alias ExXendit.Error
  alias ExXendit.Money
  alias ExXendit.Params

  @type status :: :pending | :succeeded | :failed | :unknown

  @type t :: %__MODULE__{
          id: String.t() | nil,
          reference_id: String.t() | nil,
          payment_id: String.t() | nil,
          status: status(),
          amount: integer() | nil,
          currency: String.t() | nil,
          channel_code: String.t() | nil,
          reason: String.t() | nil,
          failure_code: String.t() | nil,
          business_id: String.t() | nil,
          metadata: map() | nil,
          created: String.t() | nil,
          updated: String.t() | nil,
          raw: map()
        }

  defstruct [
    :id,
    :reference_id,
    :payment_id,
    :amount,
    :currency,
    :channel_code,
    :reason,
    :failure_code,
    :business_id,
    :metadata,
    :created,
    :updated,
    status: :unknown,
    raw: %{}
  ]

  @statuses %{"PENDING" => :pending, "SUCCEEDED" => :succeeded, "FAILED" => :failed}

  @doc """
  Refunds a payment, in full or in part.

  ## Params

  A map with atom or string keys.

    * `:payment_id`* - the payment (`py-...`), not the payment request. Legacy
      ids are accepted by Xendit too (`ewc_...` e-wallet charges, card charges)
    * `:reference_id`* - your reference for this refund, new for every refund
    * `:reason`* - `"FRAUDULENT"`, `"DUPLICATE"`, `"REQUESTED_BY_CUSTOMER"`,
      `"CANCELLATION"` or `"OTHERS"`
    * `:amount` - integer in minor units for a partial refund, together with
      `:currency` (the currency of the payment; used for the conversion, not
      sent). Leave both out for a full refund
    * `:metadata`

  Maya refuses a partial refund on the day of the payment (HTTP 403,
  `INELIGIBLE_TRANSACTION`); a full refund works at once.

  A refund can come back as `:pending`: wait for the `refund.succeeded` or
  `refund.failed` webhook, or read it again with `get/2`.

  ## Examples

      ExXendit.Refund.create(
        %{
          payment_id: "py-1402feb0-bb79-47ae-9d1e-e69394d3949c",
          reference_id: "refund-order-1001",
          reason: "REQUESTED_BY_CUSTOMER",
          amount: 50_000,
          currency: "PHP"
        },
        "refund-order-1001",
        secret_key: cell_key
      )
      #=> {:ok, %ExXendit.Refund{id: "rfd-...", status: :succeeded, amount: 50_000, currency: "PHP"}}
  """
  @spec create(map(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def create(params, idempotency_key, opts \\ []) do
    with {:ok, body} <- Params.body(params, "amount", drop_currency: true),
         {:ok, body} <- Client.post("/v3/refunds", body, idempotency_key, opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Reads a refund (`rfd-...`). Refund ids of the legacy refund API are not
  supported by Xendit here.

  ## Examples

      ExXendit.Refund.get("rfd-1402feb0-8b79-85ae-9d1e-e69394d3949c")
      #=> {:ok, %ExXendit.Refund{status: :succeeded, ...}}
  """
  @spec get(String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def get(refund_id, opts \\ []) do
    with {:ok, id} <- Params.id(refund_id),
         {:ok, body} <- Client.get("/v3/refunds/#{id}", opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Lists the refunds of a payment (`py-...`). Xendit has no lookup by your own
  `reference_id`; to find out whether a refund you sent arrived, list the
  payment's refunds and compare `reference_id`. There is no paging.

  ## Examples

      ExXendit.Refund.list("py-1402feb0-bb79-47ae-9d1e-e69394d3949c")
      #=> {:ok, [%ExXendit.Refund{reference_id: "refund-1001", status: :succeeded, ...}]}
  """
  @spec list(String.t(), Client.opts()) :: {:ok, [t()]} | {:error, Error.t()}
  def list(payment_id, opts \\ []) do
    with {:ok, id} <- Params.id(payment_id),
         opts = Keyword.put(opts, :params, payment_id: id),
         {:ok, body} <- Client.get("/v3/refunds", opts) do
      {:ok, for(%{} = refund <- List.wrap(body["data"]), do: from_map(refund))}
    end
  end

  @doc """
  Builds the struct from a decoded Xendit refund. It accepts any map and never
  raises: what cannot be read becomes `nil`.

  ## Examples

      iex> refund = ExXendit.Refund.from_map(%{
      ...>   "refund_id" => "rfd-1",
      ...>   "payment_id" => "py-1",
      ...>   "status" => "SUCCEEDED",
      ...>   "amount" => 500,
      ...>   "currency" => "PHP"
      ...> })
      iex> {refund.id, refund.status, refund.amount, refund.currency}
      {"rfd-1", :succeeded, 50000, "PHP"}
  """
  @spec from_map(map()) :: t()
  def from_map(%{} = map) do
    currency = Params.string(map["currency"])

    %__MODULE__{
      id: Params.string(map["refund_id"]),
      reference_id: Params.string(map["reference_id"]),
      payment_id: Params.string(map["payment_id"]),
      status: Map.get(@statuses, map["status"], :unknown),
      amount: Money.to_minor(map["amount"], currency),
      currency: currency,
      channel_code: Params.string(map["channel_code"]),
      reason: Params.string(map["reason"]),
      failure_code: Params.string(map["failure_code"]),
      business_id: Params.string(map["business_id"]),
      metadata: if(is_map(map["metadata"]), do: map["metadata"]),
      created: Params.string(map["created"]),
      updated: Params.string(map["updated"]),
      raw: map
    }
  end
end
