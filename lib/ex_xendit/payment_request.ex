defmodule ExXendit.PaymentRequest do
  @moduledoc """
  Payment requests of Xendit's Payments API v3: the way to take a GCash or
  Maya payment.

  Docs: https://docs.xendit.co/apidocs/create-payment-request

  Every function returns `{:ok, %ExXendit.Payment{}}` (with
  `object: :payment_request`) or `{:error, %ExXendit.Error{}}`. The last
  argument takes the options of `ExXendit.Client` (`:secret_key`, `:base_url`,
  `:api_version`, `:for_user_id`, ...).

  ## The flow

  1. `create/3`, then send the customer to `ExXendit.Payment.redirect_url/2`.
  2. Xendit calls your webhook (`ExXendit.Webhook`) with `payment.capture` or
     `payment.failure`.
  3. Read the payment again with `get/2` or `ExXendit.Payment.get/2` before
     you deliver anything: the webhook is only a hint.
  4. Refund with `ExXendit.Refund.create/3` and the `payment_id`.
  """

  alias ExXendit.Client
  alias ExXendit.Error
  alias ExXendit.Params
  alias ExXendit.Payment

  @doc """
  Creates a payment request.

  ## Params

  A map with atom or string keys. Everything except `:amount` is sent to
  Xendit as it is.

    * `:reference_id`* - your reference, 1 to 255 characters
    * `:currency`* - for example `"PHP"`
    * `:amount`* - integer in minor units (`125_000` for PHP 1,250.00). Sent
      to Xendit as `request_amount` in major units. A float is refused
    * `:channel_code`* - `"GCASH"` or `"PAYMAYA"` (Maya)
    * `:channel_properties` - for GCash and Maya: `success_return_url`,
      `failure_return_url`, `cancel_return_url` (GCash drops the last one)
    * `:type` - default `"PAY"`
    * `:country` - `"PH"`
    * `:capture_method` - `"AUTOMATIC"` (default at Xendit) or `"MANUAL"`
    * `:description`, `:metadata`, `:customer_id`, `:customer`

  ## Examples

      ExXendit.PaymentRequest.create(
        %{
          reference_id: "order-1001",
          country: "PH",
          currency: "PHP",
          amount: 125_000,
          channel_code: "GCASH",
          channel_properties: %{
            success_return_url: "https://example.com/pay/success",
            failure_return_url: "https://example.com/pay/failure",
            cancel_return_url: "https://example.com/pay/cancel"
          }
        },
        "order-1001-attempt-1",
        secret_key: cell_key
      )
      #=> {:ok, %ExXendit.Payment{object: :payment_request, id: "pr-...",
      #=>        status: :requires_action, amount: 125_000, currency: "PHP",
      #=>        actions: [%{type: "REDIRECT_CUSTOMER", descriptor: "WEB_URL", value: "https://..."}]}}

      ExXendit.PaymentRequest.create(%{reference_id: "order-1001", currency: "PHP", amount: 12.5}, "k")
      #=> {:error, %ExXendit.Error{kind: :validation, code: "INVALID_AMOUNT"}}
  """
  @spec create(map(), String.t(), Client.opts()) :: {:ok, Payment.t()} | {:error, Error.t()}
  def create(params, idempotency_key, opts \\ []) do
    with {:ok, body} <- Params.body(params, "request_amount"),
         body = Map.put_new(body, "type", "PAY"),
         {:ok, body} <- Client.post("/v3/payment_requests", body, idempotency_key, opts) do
      {:ok, Payment.from_map(body)}
    end
  end

  @doc """
  Reads a payment request (`pr-...`). Once the customer has paid,
  `payment_id` holds the id of the payment.

  ## Examples

      ExXendit.PaymentRequest.get("pr-1102feb0-bb79-47ae-9d1e-e69394d3949c")
      #=> {:ok, %ExXendit.Payment{object: :payment_request, status: :succeeded,
      #=>        payment_id: "py-1402feb0-bb79-47ae-9d1e-e69394d3949c", ...}}
  """
  @spec get(String.t(), Client.opts()) :: {:ok, Payment.t()} | {:error, Error.t()}
  def get(payment_request_id, opts \\ []) do
    with {:ok, id} <- Params.id(payment_request_id),
         {:ok, body} <- Client.get("/v3/payment_requests/#{id}", opts) do
      {:ok, Payment.from_map(body)}
    end
  end

  @doc """
  Cancels a payment request that has not been paid.

  ## Examples

      ExXendit.PaymentRequest.cancel("pr-1102feb0-bb79-47ae-9d1e-e69394d3949c", "cancel-order-1001")
      #=> {:ok, %ExXendit.Payment{object: :payment_request, status: :canceled, ...}}
  """
  @spec cancel(String.t(), String.t(), Client.opts()) :: {:ok, Payment.t()} | {:error, Error.t()}
  def cancel(payment_request_id, idempotency_key, opts \\ []) do
    with {:ok, id} <- Params.id(payment_request_id),
         {:ok, body} <-
           Client.post("/v3/payment_requests/#{id}/cancel", nil, idempotency_key, opts) do
      {:ok, Payment.from_map(body)}
    end
  end

  @doc """
  Test mode only: makes Xendit treat the payment request as paid. Xendit
  answers with status `PENDING` and sends the result as a webhook; read the
  payment request again to see it.

  Xendit supports this for virtual accounts, over-the-counter and QR channels
  only. For an e-wallet (GCash, Maya) it answers
  `{:error, %ExXendit.Error{code: "PAYMENT_METHOD_NOT_SUPPORTED"}}`: in test
  mode an e-wallet payment is completed on the page behind
  `ExXendit.Payment.redirect_url/2`, with its "Proceed to Pay" button.

  `params` holds `:amount` (integer minor units) and `:currency`.

  ## Examples

      ExXendit.PaymentRequest.simulate(
        "pr-1102feb0-bb79-47ae-9d1e-e69394d3949c",
        %{amount: 125_000, currency: "PHP"},
        "simulate-order-1001"
      )
      #=> {:ok, %ExXendit.Payment{object: :payment_request, status: :pending, ...}}
  """
  @spec simulate(String.t(), map(), String.t(), Client.opts()) ::
          {:ok, Payment.t()} | {:error, Error.t()}
  def simulate(payment_request_id, params, idempotency_key, opts \\ []) do
    with {:ok, id} <- Params.id(payment_request_id),
         {:ok, body} <- Params.body(params, "amount", amount_required: true, drop_currency: true),
         {:ok, body} <-
           Client.post("/v3/payment_requests/#{id}/simulate", body, idempotency_key, opts) do
      payment = Payment.from_map(body)
      {:ok, %{payment | id: payment.id || id, payment_request_id: id}}
    end
  end
end
