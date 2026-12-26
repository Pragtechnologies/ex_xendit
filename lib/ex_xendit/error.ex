defmodule ExXendit.Error do
  @moduledoc """
  The one error value returned by the Payments API v3 modules
  (`ExXendit.PaymentRequest`, `ExXendit.Payment`, `ExXendit.Refund`,
  `ExXendit.Webhook`).

  ## Fields

    * `:kind` - what went wrong, as an atom (see `t:kind/0`)
    * `:code` - Xendit's `error_code` (for example `"DATA_NOT_FOUND"`), or a
      code of this library for errors that never reached Xendit
    * `:message` - a text for logs, never for end users
    * `:status` - the HTTP status, `nil` when there was no response
    * `:retryable?` - `true` when the same call may succeed later. Repeat a
      write only with the same idempotency key and `reference_id`, and after a
      5xx or a transport error read the object first when you can
    * `:raw` - the decoded response body, `nil` when there was none

  The secret key is never part of an error.
  """

  @typedoc """
  The kind of an error.

    * `:validation` - HTTP 400, or arguments this library refused before calling
    * `:authentication` - HTTP 401, or no secret key configured
    * `:forbidden` - HTTP 403
    * `:not_found` - HTTP 404
    * `:conflict` - HTTP 409
    * `:rate_limited` - HTTP 429
    * `:unavailable` - HTTP 503
    * `:server` - any other 5xx
    * `:transport` - no HTTP response (timeout, connection closed, DNS)
    * `:invalid_response` - a response this library could not read
    * `:invalid_token` - a webhook whose callback token is missing or wrong
    * `:invalid_payload` - a webhook body that is not a Xendit event
    * `:unknown_event` - a webhook event type this library does not handle
  """
  @type kind ::
          :validation
          | :authentication
          | :forbidden
          | :not_found
          | :conflict
          | :rate_limited
          | :unavailable
          | :server
          | :transport
          | :invalid_response
          | :invalid_token
          | :invalid_payload
          | :unknown_event

  @type t :: %__MODULE__{
          kind: kind(),
          code: String.t() | nil,
          message: String.t(),
          status: non_neg_integer() | nil,
          retryable?: boolean(),
          raw: term()
        }

  @enforce_keys [:kind, :message]
  defstruct [:kind, :code, :message, :status, :raw, retryable?: false]

  @retryable_codes ~w(
    TEMPORARILY_UNAVAILABLE REFUND_TEMPORARILY_UNAVAILABLE CHANNEL_UNAVAILABLE
    ISSUER_UNAVAILABLE PAYMENT_REQUEST_RATE_LIMITED RATE_LIMIT_EXCEEDED
  )

  @doc """
  Builds an error that did not come from an HTTP response.

  ## Examples

      iex> error = ExXendit.Error.new(:validation, "MISSING_REFERENCE_ID", "reference_id is required")
      iex> {error.kind, error.code, error.status, error.retryable?}
      {:validation, "MISSING_REFERENCE_ID", nil, false}
  """
  @spec new(kind(), String.t() | nil, String.t()) :: t()
  def new(kind, code, message) do
    %__MODULE__{kind: kind, code: code, message: message, retryable?: kind == :transport}
  end

  @doc """
  Builds an error from an HTTP status and the decoded body of a response.

  ## Examples

      iex> body = %{"error_code" => "DATA_NOT_FOUND", "message" => "Not found"}
      iex> error = ExXendit.Error.from_response(404, body)
      iex> {error.kind, error.code, error.message, error.status, error.retryable?}
      {:not_found, "DATA_NOT_FOUND", "Not found", 404, false}

      iex> ExXendit.Error.from_response(503, "upstream down").retryable?
      true
  """
  @spec from_response(non_neg_integer(), term()) :: t()
  def from_response(status, body) do
    code = field(body, "error_code")

    %__MODULE__{
      kind: kind(status),
      code: code,
      message: field(body, "message") || "HTTP #{status}",
      status: status,
      retryable?: status == 429 or status >= 500 or code in @retryable_codes,
      raw: body
    }
  end

  defp field(%{} = body, key) do
    case body do
      %{^key => value} when is_binary(value) -> value
      _ -> nil
    end
  end

  defp field(_body, _key), do: nil

  defp kind(400), do: :validation
  defp kind(401), do: :authentication
  defp kind(403), do: :forbidden
  defp kind(404), do: :not_found
  defp kind(409), do: :conflict
  defp kind(429), do: :rate_limited
  defp kind(503), do: :unavailable
  defp kind(status) when status >= 500, do: :server
  defp kind(_status), do: :invalid_response
end
