defmodule ExXendit.Webhook do
  @moduledoc """
  Verifies and parses the webhooks of Xendit's Payments API v3.

  Docs: https://docs.xendit.co/docs/handling-webhooks and
  https://docs.xendit.co/apidocs/payment-webhook-notification

  Xendit does not sign its webhooks. The only proof of origin is the static
  token of your account in the `x-callback-token` header, so:

    * compare the token in constant time (`verify_token/2` does),
    * treat the event as a hint and read the payment or refund again from
      Xendit before you deliver anything,
    * expect the same event more than once and in any order; store
      `event.id` and skip what you have seen (`construct_event/3` with
      `:seen?`).

  ## Events

  | Xendit event             | `:type`                   | `:data`               |
  | ------------------------ | ------------------------- | --------------------- |
  | `payment.capture`        | `:payment_capture`        | `%ExXendit.Payment{}` |
  | `payment.authorization`  | `:payment_authorization`  | `%ExXendit.Payment{}` |
  | `payment.failure`        | `:payment_failure`        | `%ExXendit.Payment{}` |
  | `payment.expiry`         | `:payment_expiry`         | `%ExXendit.Payment{}` |
  | `payment_request.expiry` | `:payment_request_expiry` | `%ExXendit.Payment{}` |
  | `refund.succeeded`       | `:refund_succeeded`       | `%ExXendit.Refund{}`  |
  | `refund.failed`          | `:refund_failed`          | `%ExXendit.Refund{}`  |
  | `account.verification`   | `:account_verification`   | `%ExXendit.Account{}` |
  | `account.suspected`      | `:account_suspected`      | `%ExXendit.Account{}` |
  | `account.suspended`      | `:account_suspended`      | `%ExXendit.Account{}` |
  | `account.cleared`        | `:account_cleared`        | `%ExXendit.Account{}` |
  | `split.payment`          | `:split_payment`          | `%ExXendit.Webhook.SplitPayment{}` |
  | `payment_session.completed` | `:payment_session_completed` | `%ExXendit.Session{}` |
  | `payment_session.expired`   | `:payment_session_expired`   | `%ExXendit.Session{}` |
  | `payment_token.activation`  | `:payment_token_activation`  | `%ExXendit.PaymentToken{}` |
  | `payment_token.failure`     | `:payment_token_failure`     | `%ExXendit.PaymentToken{}` |
  | `payment_token.expiry`      | `:payment_token_expiry`      | `%ExXendit.PaymentToken{}` |
  | `recurring.plan.activated`   | `:recurring_plan_activated`   | `%ExXendit.Subscription{}` |
  | `recurring.plan.inactivated` | `:recurring_plan_inactivated` | `%ExXendit.Subscription{}` |
  | `recurring.cycle.created`    | `:recurring_cycle_created`    | `%ExXendit.Subscription.Cycle{}` |
  | `recurring.cycle.retrying`   | `:recurring_cycle_retrying`   | `%ExXendit.Subscription.Cycle{}` |
  | `recurring.cycle.succeeded`  | `:recurring_cycle_succeeded`  | `%ExXendit.Subscription.Cycle{}` |
  | `recurring.cycle.failed`     | `:recurring_cycle_failed`     | `%ExXendit.Subscription.Cycle{}` |
  | `recurring.cycle.force_attempt_failed` | `:recurring_cycle_force_attempt_failed` | `%ExXendit.Subscription.Cycle{}` |
  | `v3_payout.succeeded`          | `:payout_succeeded`          | `%ExXendit.Payout{}` |
  | `v3_payout.failed`             | `:payout_failed`             | `%ExXendit.Payout{}` |
  | `v3_payout.reversed`           | `:payout_reversed`           | `%ExXendit.Payout{}` |
  | `v3_payout.rejected`           | `:payout_rejected`           | `%ExXendit.Payout{}` |
  | `v3_payout.pending_compliance` | `:payout_pending_compliance` | `%ExXendit.Payout{}` |

  For `account.verification` read `data.kyc_status`; take live payments for a
  sub-account only after `:passed`. Xendit does not resend this event: use
  `ExXendit.Account.get_verification/2` to catch up.

  A cycle that is paid also produces a `payment.capture` event, and a failed
  one a `payment.failure` event. Xendit documents no `x-callback-token` on the
  session webhook page; this library requires the token for every event all
  the same.

  Any other event is `{:error, %ExXendit.Error{kind: :unknown_event}}`.
  Answer Xendit with HTTP 200 for those too, or it will retry for a day.

  ## In a Phoenix controller

  Read the raw body or the parsed params; both work.

      def xendit(conn, params) do
        case ExXendit.Webhook.construct_event(params, conn.req_headers,
               callback_token: token_of_this_cell,
               seen?: &MyApp.Payments.webhook_seen?/1
             ) do
          {:ok, event} -> MyApp.Payments.enqueue(event); send_resp(conn, 200, "")
          {:duplicate, _event} -> send_resp(conn, 200, "")
          {:error, %ExXendit.Error{kind: :invalid_token}} -> send_resp(conn, 401, "")
          {:error, %ExXendit.Error{kind: :unknown_event}} -> send_resp(conn, 200, "")
          {:error, _error} -> send_resp(conn, 400, "")
        end
      end
  """

  alias ExXendit.Account
  alias ExXendit.Error
  alias ExXendit.Money
  alias ExXendit.Params
  alias ExXendit.Payment
  alias ExXendit.Payout
  alias ExXendit.PaymentToken
  alias ExXendit.Refund
  alias ExXendit.Session
  alias ExXendit.Subscription
  alias ExXendit.Subscription.Cycle

  defmodule SplitPayment do
    @moduledoc """
    One route of a split rule applied to a payment, from a `split.payment`
    webhook. Xendit sends one event per route.

      * `:id` - the id of this split
      * `:split_rule_id`, `:reference_id` (of the route), `:payment_id`,
        `:payment_reference_id`, `:source_account_id`, `:destination_account_id`
      * `:status` - `:completed`, `:failed` or `:unknown`
      * `:amount` - integer minor units; `:currency`
      * `:failure_code` - for example `"INSUFFICIENT_BALANCE"`
      * `:raw` - the decoded `data`
    """

    @type t :: %__MODULE__{
            id: String.t() | nil,
            split_rule_id: String.t() | nil,
            reference_id: String.t() | nil,
            payment_id: String.t() | nil,
            payment_reference_id: String.t() | nil,
            source_account_id: String.t() | nil,
            destination_account_id: String.t() | nil,
            status: :completed | :failed | :unknown,
            amount: integer() | nil,
            currency: String.t() | nil,
            failure_code: String.t() | nil,
            raw: map()
          }

    defstruct [
      :id,
      :split_rule_id,
      :reference_id,
      :payment_id,
      :payment_reference_id,
      :source_account_id,
      :destination_account_id,
      :amount,
      :currency,
      :failure_code,
      status: :unknown,
      raw: %{}
    ]
  end

  defmodule Event do
    @moduledoc """
    A parsed Xendit webhook.

      * `:id` - the key to deduplicate on: the `webhook-id` header when Xendit
        sends one, otherwise built from the event name, the id of the object
        and its status (for example
        `"payment.capture:py-...:SUCCEEDED"`)
      * `:type` - the event as an atom, see `ExXendit.Webhook`
      * `:name` - the event name as sent by Xendit
      * `:data` - `%ExXendit.Payment{}`, `%ExXendit.Refund{}`,
        `%ExXendit.Account{}` or `%ExXendit.Webhook.SplitPayment{}`
      * `:business_id`, `:created`, `:api_version` - from the envelope
      * `:raw` - the decoded body
    """

    @type type ::
            :payment_capture
            | :payment_authorization
            | :payment_failure
            | :payment_expiry
            | :payment_request_expiry
            | :refund_succeeded
            | :refund_failed
            | :account_verification
            | :account_suspected
            | :account_suspended
            | :account_cleared
            | :split_payment
            | :payment_session_completed
            | :payment_session_expired
            | :payment_token_activation
            | :payment_token_failure
            | :payment_token_expiry
            | :recurring_plan_activated
            | :recurring_plan_inactivated
            | :recurring_cycle_created
            | :recurring_cycle_retrying
            | :recurring_cycle_succeeded
            | :recurring_cycle_failed
            | :recurring_cycle_force_attempt_failed
            | :payout_succeeded
            | :payout_failed
            | :payout_reversed
            | :payout_rejected
            | :payout_pending_compliance

    @type t :: %__MODULE__{
            id: String.t(),
            type: type(),
            name: String.t(),
            data:
              ExXendit.Payment.t()
              | ExXendit.Refund.t()
              | ExXendit.Account.t()
              | ExXendit.Webhook.SplitPayment.t()
              | ExXendit.Session.t()
              | ExXendit.PaymentToken.t()
              | ExXendit.Subscription.t()
              | ExXendit.Subscription.Cycle.t()
              | ExXendit.Payout.t(),
            business_id: String.t() | nil,
            created: String.t() | nil,
            api_version: String.t() | nil,
            raw: map()
          }

    @enforce_keys [:id, :type, :name, :data]
    defstruct [:id, :type, :name, :data, :business_id, :created, :api_version, raw: %{}]
  end

  @events %{
    "payment.capture" => {:payment_capture, :payment},
    "payment.authorization" => {:payment_authorization, :payment},
    "payment.failure" => {:payment_failure, :payment},
    "payment.expiry" => {:payment_expiry, :payment},
    "payment_request.expiry" => {:payment_request_expiry, :payment},
    "refund.succeeded" => {:refund_succeeded, :refund},
    "refund.failed" => {:refund_failed, :refund},
    "account.verification" => {:account_verification, :account},
    "account.suspected" => {:account_suspected, :account},
    "account.suspended" => {:account_suspended, :account},
    "account.cleared" => {:account_cleared, :account},
    "split.payment" => {:split_payment, :split_payment},
    "payment_session.completed" => {:payment_session_completed, :session},
    "payment_session.expired" => {:payment_session_expired, :session},
    "payment_token.activation" => {:payment_token_activation, :payment_token},
    "payment_token.failure" => {:payment_token_failure, :payment_token},
    "payment_token.expiry" => {:payment_token_expiry, :payment_token},
    "recurring.plan.activated" => {:recurring_plan_activated, :plan},
    "recurring.plan.inactivated" => {:recurring_plan_inactivated, :plan},
    "recurring.cycle.created" => {:recurring_cycle_created, :cycle},
    "recurring.cycle.retrying" => {:recurring_cycle_retrying, :cycle},
    "recurring.cycle.succeeded" => {:recurring_cycle_succeeded, :cycle},
    "recurring.cycle.failed" => {:recurring_cycle_failed, :cycle},
    "recurring.cycle.force_attempt_failed" => {:recurring_cycle_force_attempt_failed, :cycle},
    "v3_payout.succeeded" => {:payout_succeeded, :payout},
    "v3_payout.failed" => {:payout_failed, :payout},
    "v3_payout.reversed" => {:payout_reversed, :payout},
    "v3_payout.rejected" => {:payout_rejected, :payout},
    "v3_payout.pending_compliance" => {:payout_pending_compliance, :payout}
  }

  @type headers :: [{String.t(), String.t() | [String.t()]}] | %{String.t() => term()}

  @doc """
  Compares the token Xendit sent with the one you expect, in constant time.

  ## Examples

      iex> ExXendit.Webhook.verify_token("synthetic-token", "synthetic-token")
      :ok

      iex> {:error, error} = ExXendit.Webhook.verify_token("guess", "synthetic-token")
      iex> error.kind
      :invalid_token

      iex> {:error, error} = ExXendit.Webhook.verify_token(nil, "synthetic-token")
      iex> error.kind
      :invalid_token
  """
  @spec verify_token(term(), term()) :: :ok | {:error, Error.t()}
  def verify_token(received, expected)
      when is_binary(received) and is_binary(expected) and expected != "" do
    # Hashing first gives equal lengths, so the comparison leaks neither the
    # token nor its length.
    if :crypto.hash_equals(:crypto.hash(:sha256, received), :crypto.hash(:sha256, expected)),
      do: :ok,
      else: invalid_token()
  end

  def verify_token(_received, _expected), do: invalid_token()

  defp invalid_token do
    {:error,
     Error.new(:invalid_token, "INVALID_CALLBACK_TOKEN", "callback token missing or wrong")}
  end

  @doc """
  Parses a webhook body (the raw JSON string or the decoded map) into an
  `ExXendit.Webhook.Event`. It does not check the token; use
  `construct_event/3` for a request from the network. It never raises.

  ## Examples

      iex> body = ~s({"event":"refund.succeeded","business_id":"b-1","created":"2026-12-26T00:00:00Z",
      ...>   "data":{"refund_id":"rfd-1","payment_id":"py-1","status":"SUCCEEDED","amount":500,"currency":"PHP"}})
      iex> {:ok, event} = ExXendit.Webhook.parse(body)
      iex> {event.type, event.id, event.data.amount}
      {:refund_succeeded, "refund.succeeded:rfd-1:SUCCEEDED", 50000}

      iex> {:error, error} = ExXendit.Webhook.parse(~s({"event":"payout.succeeded","data":{}}))
      iex> {error.kind, error.code}
      {:unknown_event, "payout.succeeded"}

      iex> {:error, error} = ExXendit.Webhook.parse("not json")
      iex> error.kind
      :invalid_payload
  """
  @spec parse(term()) :: {:ok, Event.t()} | {:error, Error.t()}
  def parse(body), do: parse(body, nil)

  defp parse(body, webhook_id) when is_binary(body) do
    case Jason.decode(body) do
      {:ok, decoded} -> parse(decoded, webhook_id)
      {:error, _error} -> invalid_payload("the body is not JSON")
    end
  end

  defp parse(%{"event" => name, "data" => %{} = data} = body, webhook_id) when is_binary(name) do
    case @events do
      %{^name => {type, kind}} ->
        data = data(kind, data)
        {:ok, event(type, name, data, data.id, webhook_id, body)}

      _ ->
        {:error,
         %Error{
           kind: :unknown_event,
           code: String.slice(name, 0, 100),
           message: "event type not handled by ex_xendit",
           raw: body
         }}
    end
  end

  defp parse(_body, _webhook_id), do: invalid_payload("the body is not a Xendit event")

  defp invalid_payload(message),
    do: {:error, Error.new(:invalid_payload, "INVALID_WEBHOOK_PAYLOAD", message)}

  defp data(:payment, data), do: Payment.from_map(data)
  defp data(:refund, data), do: Refund.from_map(data)
  defp data(:account, data), do: Account.from_map(data)
  defp data(:session, data), do: Session.from_map(data)
  defp data(:payment_token, data), do: PaymentToken.from_map(data)
  defp data(:plan, data), do: Subscription.from_map(data)
  defp data(:cycle, data), do: Cycle.from_map(data)
  defp data(:payout, data), do: Payout.from_map(data)

  defp data(:split_payment, data) do
    currency = Params.string(data["currency"])

    %SplitPayment{
      id: Params.string(data["id"]),
      split_rule_id: Params.string(data["split_rule_id"]),
      reference_id: Params.string(data["reference_id"]),
      payment_id: Params.string(data["payment_id"]),
      payment_reference_id: Params.string(data["payment_reference_id"]),
      source_account_id: Params.string(data["source_account_id"]),
      destination_account_id: Params.string(data["destination_account_id"]),
      status:
        Map.get(%{"COMPLETED" => :completed, "FAILED" => :failed}, data["status"], :unknown),
      amount: Money.to_minor(data["amount"], currency),
      currency: currency,
      failure_code: Params.string(data["failure_code"]),
      raw: data
    }
  end

  # The state that makes two events about the same object different: its
  # status, or for an account verification its KYC status.
  defp state(%{"kyc" => %{"status" => status}}), do: Params.string(status)

  # A cycle can retry several times in the same status; the attempt count
  # keeps those events apart.
  defp state(%{"attempt_count" => count, "forced_attempt_count" => forced} = data)
       when is_integer(count) and is_integer(forced),
       do: "#{Params.string(data["status"])}:#{count}:#{forced}"

  defp state(data), do: Params.string(data["status"])

  defp event(type, name, data, object_id, webhook_id, body) do
    %Event{
      id: webhook_id || "#{name}:#{object_id}:#{state(data.raw)}",
      type: type,
      name: name,
      data: data,
      business_id: Params.string(body["business_id"]),
      created: Params.string(body["created"]),
      api_version: Params.string(body["api_version"]),
      raw: body
    }
  end

  @doc """
  Checks the callback token of a webhook request, then parses it.

  `headers` are the request headers as a list of pairs (`conn.req_headers`)
  or a map; names are matched without regard to case.

  ## Options

    * `:callback_token` - the token to expect. Default:
      `config :ex_xendit, :callback_token`. With no token configured every
      request is refused
    * `:seen?` - a function that takes `event.id` and says whether you have
      handled it before; then the result is `{:duplicate, event}`

  ## Examples

      iex> body = ~s({"event":"payment.capture","data":{"payment_id":"py-1","status":"SUCCEEDED",
      ...>   "request_amount":1250,"currency":"PHP"}})
      iex> headers = [{"x-callback-token", "synthetic-token"}, {"webhook-id", "wh-1"}]
      iex> {:ok, event} = ExXendit.Webhook.construct_event(body, headers, callback_token: "synthetic-token")
      iex> {event.id, event.type, event.data.amount}
      {"wh-1", :payment_capture, 125000}
      iex> {:duplicate, _event} =
      ...>   ExXendit.Webhook.construct_event(body, headers,
      ...>     callback_token: "synthetic-token",
      ...>     seen?: fn id -> id == "wh-1" end
      ...>   )
      iex> {:error, error} = ExXendit.Webhook.construct_event(body, headers, callback_token: "another")
      iex> error.kind
      :invalid_token
  """
  @spec construct_event(term(), headers() | term(), keyword()) ::
          {:ok, Event.t()} | {:duplicate, Event.t()} | {:error, Error.t()}
  def construct_event(body, headers, opts \\ []) do
    expected =
      Keyword.get(opts, :callback_token) || Application.get_env(:ex_xendit, :callback_token)

    seen? = Keyword.get(opts, :seen?, fn _id -> false end)

    with :ok <- verify_token(header(headers, "x-callback-token"), expected),
         {:ok, event} <- parse(body, header(headers, "webhook-id")) do
      if seen?.(event.id), do: {:duplicate, event}, else: {:ok, event}
    end
  end

  defp header(%{} = headers, name), do: headers |> Map.to_list() |> header(name)

  defp header(headers, name) when is_list(headers) do
    headers = if List.improper?(headers), do: [], else: headers

    Enum.find_value(headers, fn
      {key, value} when is_binary(key) ->
        if String.downcase(key) == name, do: header_value(value)

      _other ->
        nil
    end)
  end

  defp header(_headers, _name), do: nil

  defp header_value(value) when is_binary(value) and value != "", do: value
  defp header_value([value | _rest]), do: header_value(value)
  defp header_value(_value), do: nil
end
