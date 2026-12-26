defmodule ExXendit.Payout do
  @moduledoc """
  Payouts v3: sending money from your Xendit balance to a bank account or an
  e-wallet.

  Docs: https://docs.xendit.co/apidocs/create-payout-v3

  Every function here sends `api-version: 2025-09-01` unless you pass another
  `:api_version`. The secret key needs the Money-out permission.

  A payout is not final when `create/3` answers: it starts as `:accepted`,
  passes `:routing` and `:requested`, and ends as `:succeeded` or `:failed`
  (in test mode about three and a half minutes later, earlier than
  `estimated_arrival_time` says). A wrong account is reported only then, as
  `failure_code`, not by `create/3`. Wait for the
  `v3_payout.succeeded` or `v3_payout.failed` webhook (see `ExXendit.Webhook`)
  or read the payout again. A `:succeeded` payout can still become
  `:reversed` later when the bank sends the money back.

  ## Recipients (as Xendit behaved in test mode, 26 Dec 2026)

    * An e-wallet (`routing_type_1: "WALLET"`, `routing_value_1: "PH_GCASH"`)
      is accepted only for a recipient of type `"INDIVIDUAL"`. For a
      `"BUSINESS"` the answer is 400 "WALLET routing is only supported for
      INDIVIDUAL recipients".
    * A bank is `routing_type_1: "SWIFT"` with the bank's SWIFT code (8 or 11
      characters) as `routing_value_1`, not a channel code like `PH_BDO`.
    * `address` needs `country`, `city` and `street_line_1`.
    * Xendit sets `type` itself: `"B2C"` for a person, `"B2B"` for a business.

  ## Amounts

  Payouts v3 take and return integer minor units on the wire (`50000` for
  PHP 500.00), unlike the Payments API. This library uses minor units
  everywhere, so nothing is converted here; a float is refused
  (`INVALID_AMOUNT`).

  ## Fields

    * `:id` - the payout id (`po-...`)
    * `:reference_id`
    * `:status` - `:accepted`, `:pending_compliance_assessment`, `:routing`,
      `:requested`, `:ready`, `:locked`, `:succeeded`, `:failed`, `:rejected`
      (Xendit also writes `COMPLIANCE_REJECTED`), `:expired`, `:canceled`
      (Xendit writes `CANCELLED`), `:reversed`; `:unknown` for anything else
    * `:source_amount`, `:source_currency` - what leaves your balance
    * `:destination_amount`, `:destination_currency` - what arrives. In test
      mode on 26 Dec 2026 Xendit answered with the destination amount only,
      also when the request gave `:source_amount`
    * `:failure_code` - for example `"INSUFFICIENT_BALANCE"`,
      `"INVALID_DESTINATION"`, `"REJECTED_BY_CHANNEL"`,
      `"TEMPORARY_TRANSFER_ERROR"`
    * `:channel` - the recipient's `routing_value_1`: `"PH_GCASH"` for an
      e-wallet, the bank's SWIFT code for a bank
    * `:type`, `:estimated_arrival_time`, `:processor_reference`,
      `:business_id`, `:description`, `:metadata`, `:created`, `:updated`
    * `:raw` - the decoded body this struct was built from. It holds the
      recipient's name and account number: do not log it
  """

  alias ExXendit.Client
  alias ExXendit.Error
  alias ExXendit.Params

  @api_version "2025-09-01"

  @type status ::
          :accepted
          | :pending_compliance_assessment
          | :routing
          | :requested
          | :ready
          | :locked
          | :succeeded
          | :failed
          | :rejected
          | :expired
          | :canceled
          | :reversed
          | :unknown

  @type t :: %__MODULE__{
          id: String.t() | nil,
          reference_id: String.t() | nil,
          status: status(),
          source_amount: integer() | nil,
          source_currency: String.t() | nil,
          destination_amount: integer() | nil,
          destination_currency: String.t() | nil,
          failure_code: String.t() | nil,
          channel: String.t() | nil,
          type: String.t() | nil,
          estimated_arrival_time: String.t() | nil,
          processor_reference: String.t() | nil,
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
    :source_amount,
    :source_currency,
    :destination_amount,
    :destination_currency,
    :failure_code,
    :channel,
    :type,
    :estimated_arrival_time,
    :processor_reference,
    :business_id,
    :description,
    :metadata,
    :created,
    :updated,
    status: :unknown,
    raw: %{}
  ]

  @statuses %{
    "ACCEPTED" => :accepted,
    "PENDING_COMPLIANCE_ASSESSMENT" => :pending_compliance_assessment,
    "ROUTING" => :routing,
    "REQUESTED" => :requested,
    "READY" => :ready,
    "LOCKED" => :locked,
    "SUCCEEDED" => :succeeded,
    "FAILED" => :failed,
    "REJECTED" => :rejected,
    "COMPLIANCE_REJECTED" => :rejected,
    "EXPIRED" => :expired,
    "CANCELLED" => :canceled,
    "CANCELED" => :canceled,
    "REVERSED" => :reversed
  }

  @doc """
  Creates a payout. Xendit honors the idempotency key here: the same key with
  the same body returns the first payout, with another body it is refused
  (409 `DUPLICATE_ERROR`).

  ## Params

  A map with atom or string keys, sent to Xendit as it is.

    * `:reference_id`*
    * `:payout_details`* - `%{source_currency: "PHP", destination_currency:
      "PHP", source_amount: 50_000}`; give either `:source_amount` or
      `:destination_amount`, in integer minor units
    * `:recipient`* - `:type` (`"INDIVIDUAL"` with `:given_name` and
      `:surname`, or `"BUSINESS"` with `:business_name`), `:relationship`
      (for example `"SUPPLIER"`), `:address`, and `:account_details` with
      `:currency`, `:account_country`, `:account_holder_name`,
      `:account_number`, `:routing_type_1` (`"WALLET"` for an e-wallet) and
      `:routing_value_1` (the channel, for example `"PH_GCASH"`)
    * `:source_of_fund`* - for example `"BUSINESS_REVENUE"`
    * `:purpose_code`* - for example `"MEDICAL"` or `"SALARY"`
    * `:description`, `:metadata`, `:receipt_notification`

  ## Examples

      ExXendit.Payout.create(
        %{
          reference_id: "payout-2027-01-08-org-1001",
          payout_details: %{source_currency: "PHP", destination_currency: "PHP", source_amount: 1_250_000},
          recipient: %{
            type: "BUSINESS",
            business_name: "Example Clinic",
            relationship: "SUPPLIER",
            address: %{country: "PH", city: "Cebu City", street_line_1: "1 Example Street"},
            account_details: %{
              currency: "PHP",
              account_country: "PH",
              account_holder_name: "Example Clinic",
              account_number: "000000001234",
              routing_type_1: "SWIFT",
              routing_value_1: "BNORPHMM"
            }
          },
          source_of_fund: "BUSINESS_REVENUE",
          purpose_code: "MEDICAL"
        },
        "payout-2027-01-08-org-1001"
      )
      #=> {:ok, %ExXendit.Payout{id: "po-...", status: :accepted, destination_amount: 1_250_000, ...}}
  """
  @spec create(map(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def create(params, idempotency_key, opts \\ []) do
    with {:ok, body} <- Params.body(params, "amount"),
         :ok <- integer_amounts(body["payout_details"]),
         {:ok, body} <- Client.post("/v3/payouts", body, idempotency_key, version(opts)) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Reads a payout (`po-...`).

  ## Examples

      ExXendit.Payout.get("po-b2c3d4e5-f6a7-8901-bcde-f23456789012")
      #=> {:ok, %ExXendit.Payout{status: :succeeded, ...}}
  """
  @spec get(String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def get(payout_id, opts \\ []) do
    with {:ok, id} <- Params.id(payout_id),
         {:ok, body} <- Client.get("/v3/payouts/#{id}", version(opts)) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Cancels a payout that Xendit has not sent on yet (status `:accepted`,
  `:pending_compliance_assessment` or `:routing`). Later it is refused with
  403 `INELIGIBLE_TRANSACTION_STATUS` or `CANCELLATION_NOT_ALLOWED`.

  ## Examples

      ExXendit.Payout.cancel("po-b2c3d4e5-f6a7-8901-bcde-f23456789012", "payout-org-1001-cancel")
      #=> {:ok, %ExXendit.Payout{status: :canceled, ...}}
  """
  @spec cancel(String.t(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def cancel(payout_id, idempotency_key, opts \\ []) do
    with {:ok, id} <- Params.id(payout_id),
         {:ok, body} <-
           Client.post("/v3/payouts/#{id}/cancel", nil, idempotency_key, version(opts)) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Builds the struct from a decoded Xendit payout. It accepts any map and never
  raises.

  ## Examples

      iex> payout = ExXendit.Payout.from_map(%{
      ...>   "payout_id" => "po-1", "status" => "FAILED", "failure_code" => "INVALID_DESTINATION",
      ...>   "source_amount" => 50000, "source_currency" => "PHP",
      ...>   "recipient" => %{"account_details" => %{"routing_value_1" => "PH_GCASH"}}
      ...> })
      iex> {payout.id, payout.status, payout.failure_code, payout.source_amount, payout.channel}
      {"po-1", :failed, "INVALID_DESTINATION", 50000, "PH_GCASH"}
  """
  @spec from_map(map()) :: t()
  def from_map(%{} = map) do
    %__MODULE__{
      id: Params.string(map["payout_id"]),
      reference_id: Params.string(map["reference_id"]),
      status: Map.get(@statuses, map["status"], :unknown),
      source_amount: integer(map["source_amount"]),
      source_currency: Params.string(map["source_currency"]),
      destination_amount: integer(map["destination_amount"]),
      destination_currency: Params.string(map["destination_currency"]),
      failure_code: Params.string(map["failure_code"]),
      channel: channel(map["recipient"]),
      type: Params.string(map["type"]),
      estimated_arrival_time: Params.string(map["estimated_arrival_time"]),
      processor_reference: Params.string(map["processor_reference"]),
      business_id: Params.string(map["business_id"]),
      description: Params.string(map["description"]),
      metadata: if(is_map(map["metadata"]), do: map["metadata"]),
      created: Params.string(map["created"]),
      updated: Params.string(map["updated"]),
      raw: map
    }
  end

  defp channel(%{"account_details" => %{"routing_value_1" => value}}), do: Params.string(value)
  defp channel(_recipient), do: nil

  defp integer(value) when is_integer(value), do: value
  defp integer(_value), do: nil

  # Minor units only: a float here would be a hundred times off.
  defp integer_amounts(%{} = details) when not is_struct(details) do
    amounts =
      for {key, value} <- details,
          to_string(key) in ["source_amount", "destination_amount"],
          do: value

    if amounts != [] and Enum.all?(amounts, &(is_integer(&1) and &1 > 0)),
      do: :ok,
      else: invalid_amount()
  end

  defp integer_amounts(_details), do: invalid_amount()

  defp invalid_amount do
    {:error,
     Error.new(
       :validation,
       "INVALID_AMOUNT",
       "payout_details needs source_amount or destination_amount as a positive integer in minor units"
     )}
  end

  defp version(opts), do: Keyword.put_new(opts, :api_version, @api_version)
end
