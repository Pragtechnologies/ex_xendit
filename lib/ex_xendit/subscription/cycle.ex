defmodule ExXendit.Subscription.Cycle do
  @moduledoc """
  One billing cycle of a recurring plan (`ExXendit.Subscription`).

  Docs: https://docs.xendit.co/apidocs/get-subscription-cycle-2

  ## Fields

    * `:id` - the cycle id (`recy_...`)
    * `:plan_id` - the plan (`repl_...`)
    * `:reference_id`, `:customer_id`
    * `:type` - `"SCHEDULED"`, or `"IMMEDIATE"` for the charge made when the
      plan was created
    * `:cycle_number`
    * `:status` - `:scheduled`, `:pending`, `:retrying`, `:succeeded`,
      `:failed`, `:canceled` (Xendit writes `CANCELLED`); `:unknown` for
      anything else
    * `:amount` - integer minor units; `:currency`
    * `:scheduled_at` - Xendit's `scheduled_timestamp`
    * `:attempt_count`, `:forced_attempt_count`
    * `:attempts` - Xendit's `attempt_details`: a list of maps with
      `:attempt_number`, `:type` (`"INITIAL"`, `"RETRY"`, `"FORCED"`,
      `"PAYMENT_LINK"`), `:status` (`"SUCCEEDED"`, `"FAILED"`, `"PENDING"`,
      `"PENDING_FROM_SESSION"`), `:payment_id`, `:payment_token_id`,
      `:failure_code`, `:next_retry_at`, `:created`
    * `:metadata`, `:created`, `:updated`
    * `:raw` - the decoded body this struct was built from
  """

  alias ExXendit.Money
  alias ExXendit.Params

  @type status ::
          :scheduled | :pending | :retrying | :succeeded | :failed | :canceled | :unknown

  @type attempt :: %{
          attempt_number: integer() | nil,
          type: String.t() | nil,
          status: String.t() | nil,
          payment_id: String.t() | nil,
          payment_token_id: String.t() | nil,
          failure_code: String.t() | nil,
          next_retry_at: String.t() | nil,
          created: String.t() | nil
        }

  @type t :: %__MODULE__{
          id: String.t() | nil,
          plan_id: String.t() | nil,
          reference_id: String.t() | nil,
          customer_id: String.t() | nil,
          type: String.t() | nil,
          cycle_number: integer() | nil,
          status: status(),
          amount: integer() | nil,
          currency: String.t() | nil,
          scheduled_at: String.t() | nil,
          attempt_count: integer() | nil,
          forced_attempt_count: integer() | nil,
          attempts: [attempt()],
          metadata: map() | nil,
          created: String.t() | nil,
          updated: String.t() | nil,
          raw: map()
        }

  defstruct [
    :id,
    :plan_id,
    :reference_id,
    :customer_id,
    :type,
    :cycle_number,
    :amount,
    :currency,
    :scheduled_at,
    :attempt_count,
    :forced_attempt_count,
    :metadata,
    :created,
    :updated,
    status: :unknown,
    attempts: [],
    raw: %{}
  ]

  @statuses %{
    "SCHEDULED" => :scheduled,
    "PENDING" => :pending,
    "RETRYING" => :retrying,
    "SUCCEEDED" => :succeeded,
    "FAILED" => :failed,
    "CANCELLED" => :canceled,
    "CANCELED" => :canceled
  }

  @doc """
  Builds the struct from a decoded Xendit cycle. It accepts any map and never
  raises.

  ## Examples

      iex> cycle = ExXendit.Subscription.Cycle.from_map(%{
      ...>   "id" => "recy_1", "plan_id" => "repl_1", "status" => "CANCELLED",
      ...>   "amount" => 1500.5, "currency" => "PHP", "cycle_number" => 2,
      ...>   "attempt_details" => [%{"attempt_number" => 1, "type" => "INITIAL", "status" => "FAILED",
      ...>     "failure_code" => "INSUFFICIENT_BALANCE"}]
      ...> })
      iex> {cycle.status, cycle.amount, cycle.cycle_number, hd(cycle.attempts).failure_code}
      {:canceled, 150050, 2, "INSUFFICIENT_BALANCE"}
  """
  @spec from_map(map()) :: t()
  def from_map(%{} = map) do
    currency = Params.string(map["currency"])

    %__MODULE__{
      id: Params.string(map["id"]),
      plan_id: Params.string(map["plan_id"]),
      reference_id: Params.string(map["reference_id"]),
      customer_id: Params.string(map["customer_id"]),
      type: Params.string(map["type"]),
      cycle_number: integer(map["cycle_number"]),
      status: Map.get(@statuses, map["status"], :unknown),
      amount: Money.to_minor(map["amount"], currency),
      currency: currency,
      scheduled_at: Params.string(map["scheduled_timestamp"]),
      attempt_count: integer(map["attempt_count"]),
      forced_attempt_count: integer(map["forced_attempt_count"]),
      attempts: for(%{} = attempt <- List.wrap(map["attempt_details"]), do: attempt(attempt)),
      metadata: if(is_map(map["metadata"]), do: map["metadata"]),
      created: Params.string(map["created"]),
      updated: Params.string(map["updated"]),
      raw: map
    }
  end

  defp attempt(map) do
    %{
      attempt_number: integer(map["attempt_number"]),
      type: Params.string(map["type"]),
      status: Params.string(map["status"]),
      payment_id: Params.string(map["payment_id"]),
      payment_token_id: Params.string(map["payment_token_id"]),
      failure_code: Params.string(map["failure_code"]),
      next_retry_at: Params.string(map["next_retry_timestamp"]),
      created: Params.string(map["created"])
    }
  end

  defp integer(value) when is_integer(value), do: value
  defp integer(_value), do: nil
end
