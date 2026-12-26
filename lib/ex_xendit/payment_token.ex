defmodule ExXendit.PaymentToken do
  @moduledoc """
  Payment tokens of Xendit's Payments API v3: a saved card (or linked
  e-wallet) that can be charged again.

  Docs: https://docs.xendit.co/apidocs/get-payment-token

  A card token is created by Xendit when a customer saves a card in a
  `ExXendit.Session`. This library has no function to create one, because
  that call takes the card number.

  ## Charging a saved card

  Give the token to `ExXendit.PaymentRequest.create/3` in place of a channel:

      ExXendit.PaymentRequest.create(
        %{
          reference_id: "order-1002",
          payment_token_id: token.id,
          country: "PH",
          currency: "PHP",
          amount: 125_000,
          channel_properties: %{
            card_on_file_type: "MERCHANT_UNSCHEDULED",
            transaction_sequence: "SUBSEQUENT",
            success_return_url: "https://example.com/pay/success",
            failure_return_url: "https://example.com/pay/failure"
          }
        },
        "order-1002-attempt-1"
      )

  The answer can be `:succeeded` at once or `:requires_action` when the bank
  asks for 3DS; then send the customer to
  `ExXendit.Payment.redirect_url/2`. Leave `channel_code`, `customer` and
  `customer_id` out when you give a token.

  ## Fields

    * `:id` - the token id (`pt-...`)
    * `:reference_id`
    * `:status` - `:requires_action`, `:pending`, `:active`, `:failed`,
      `:expired`, `:canceled`; `:unknown` for anything else. Only an `:active`
      token can be charged
    * `:channel_code` - `"CARDS"` for a card
    * `:card` - for cards a map with `:masked_number`, `:network`, `:type`,
      `:issuer`, `:country`, `:expiry_month`, `:expiry_year`, `:fingerprint`;
      otherwise `nil`. Never a full card number
    * `:actions` - like on a payment
    * `:customer_id`, `:country`, `:currency`, `:failure_code`,
      `:business_id`, `:description`, `:metadata`, `:created`, `:updated`
    * `:raw` - the decoded body this struct was built from
  """

  alias ExXendit.Client
  alias ExXendit.Error
  alias ExXendit.Params

  @type status ::
          :requires_action | :pending | :active | :failed | :expired | :canceled | :unknown

  @type card :: %{
          masked_number: String.t() | nil,
          network: String.t() | nil,
          type: String.t() | nil,
          issuer: String.t() | nil,
          country: String.t() | nil,
          expiry_month: String.t() | nil,
          expiry_year: String.t() | nil,
          fingerprint: String.t() | nil
        }

  @type t :: %__MODULE__{
          id: String.t() | nil,
          reference_id: String.t() | nil,
          status: status(),
          channel_code: String.t() | nil,
          card: card() | nil,
          actions: [ExXendit.Payment.action()],
          customer_id: String.t() | nil,
          country: String.t() | nil,
          currency: String.t() | nil,
          failure_code: String.t() | nil,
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
    :channel_code,
    :card,
    :customer_id,
    :country,
    :currency,
    :failure_code,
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
    "REQUIRES_ACTION" => :requires_action,
    "PENDING" => :pending,
    "ACTIVE" => :active,
    "FAILED" => :failed,
    "EXPIRED" => :expired,
    "CANCELED" => :canceled
  }

  @doc """
  Reads a payment token (`pt-...`).

  ## Examples

      ExXendit.PaymentToken.get("pt-1402feb0-bb79-47ae-9d1e-e69394d3949c")
      #=> {:ok, %ExXendit.PaymentToken{status: :active, channel_code: "CARDS",
      #=>        card: %{masked_number: "5200****1005", network: "MASTERCARD", ...}}}
  """
  @spec get(String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def get(payment_token_id, opts \\ []) do
    with {:ok, id} <- Params.id(payment_token_id),
         {:ok, body} <- Client.get("/v3/payment_tokens/#{id}", opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Cancels a payment token: the saved card can no longer be charged.

  ## Examples

      ExXendit.PaymentToken.cancel("pt-1402feb0-bb79-47ae-9d1e-e69394d3949c", "remove-card-1001")
      #=> {:ok, %ExXendit.PaymentToken{status: :canceled, ...}}
  """
  @spec cancel(String.t(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def cancel(payment_token_id, idempotency_key, opts \\ []) do
    with {:ok, id} <- Params.id(payment_token_id),
         {:ok, body} <- Client.post("/v3/payment_tokens/#{id}/cancel", nil, idempotency_key, opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Builds the struct from a decoded Xendit payment token. It accepts any map
  and never raises.

  ## Examples

      iex> token = ExXendit.PaymentToken.from_map(%{
      ...>   "payment_token_id" => "pt-1",
      ...>   "status" => "ACTIVE",
      ...>   "channel_code" => "CARDS",
      ...>   "channel_properties" => %{
      ...>     "card_details" => %{"masked_card_number" => "5200****1005", "network" => "MASTERCARD",
      ...>       "expiry_month" => "12", "expiry_year" => "2030"}
      ...>   }
      ...> })
      iex> {token.id, token.status, token.card.masked_number, token.card.network}
      {"pt-1", :active, "5200****1005", "MASTERCARD"}
  """
  @spec from_map(map()) :: t()
  def from_map(%{} = map) do
    %__MODULE__{
      id: Params.string(map["payment_token_id"]),
      reference_id: Params.string(map["reference_id"]),
      status: Map.get(@statuses, map["status"], :unknown),
      channel_code: Params.string(map["channel_code"]),
      card: card(map["channel_properties"]),
      actions: ExXendit.Payment.from_map(%{"actions" => map["actions"]}).actions,
      customer_id: Params.string(map["customer_id"]),
      country: Params.string(map["country"]),
      currency: Params.string(map["currency"]),
      failure_code: Params.string(map["failure_code"]),
      business_id: Params.string(map["business_id"]),
      description: Params.string(map["description"]),
      metadata: if(is_map(map["metadata"]), do: map["metadata"]),
      created: Params.string(map["created"]),
      updated: Params.string(map["updated"]),
      raw: map
    }
  end

  defp card(%{"card_details" => %{} = card}) do
    %{
      masked_number: Params.string(card["masked_card_number"]),
      network: Params.string(card["network"]),
      type: Params.string(card["type"]),
      issuer: Params.string(card["issuer"]),
      country: Params.string(card["country"]),
      expiry_month: Params.string(card["expiry_month"]),
      expiry_year: Params.string(card["expiry_year"]),
      fingerprint: Params.string(card["fingerprint"])
    }
  end

  defp card(_channel_properties), do: nil
end
