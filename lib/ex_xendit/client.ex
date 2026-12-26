defmodule ExXendit.Client do
  @moduledoc """
  The HTTP layer of the Payments API v3 modules.

  It stands beside the legacy functions in `ExXendit` and differs from them:
  the secret key, base URL and API version can be given per call, the result
  is `{:ok, map}` or `{:error, %ExXendit.Error{}}`, and requests are retried
  only where that is safe.

  ## Options

  Every function of `ExXendit.PaymentRequest`, `ExXendit.Payment` and
  `ExXendit.Refund` takes these as its last argument:

    * `:secret_key` - the Xendit secret key. Default: `config :ex_xendit, :secret_key`
    * `:base_url` - default: `config :ex_xendit, :base_url`, then `"https://api.xendit.co"`
    * `:api_version` - the `api-version` header. Default: `"2024-11-11"`
    * `:for_user_id` - the `for-user-id` header (xenPlatform sub-account)
    * `:with_split_rule` - the `with-split-rule` header
    * `:params` - query parameters of a `GET`, as a keyword list or map
    * `:max_retries` - default `2`
    * `:retry_delay` - milliseconds, or a function of the retry count.
      Default: 500 ms, doubling
    * `:receive_timeout` - milliseconds. Default `30_000`
    * `:req_options` - extra options for `Req.new/1`, for tests

  ## Retries

  A `GET` is retried on a transport error and on HTTP 408, 429, 500, 502, 503
  and 504. A `POST` or `PATCH` is retried only on HTTP 429, where Xendit has refused the
  request before handling it. Nothing else is retried.

  ## Idempotency

  Every write takes an idempotency key and sends it as the `idempotency-key`
  header. Do not rely on it alone: Xendit does not document the header for the
  Payments API v3, and in test mode on 26 Dec 2026 a payment request created
  twice with the same key and the same `reference_id` gave two payment
  requests. Keep your own record of what you have sent, and after a timeout or
  a 5xx read the object before you send the write again.
  """

  alias ExXendit.Error

  @default_base_url "https://api.xendit.co"
  @default_api_version "2024-11-11"
  @get_retry_statuses [408, 429, 500, 502, 503, 504]

  @type opts :: [
          secret_key: String.t(),
          base_url: String.t(),
          api_version: String.t(),
          for_user_id: String.t(),
          with_split_rule: String.t(),
          idempotency_key: String.t(),
          params: keyword() | map(),
          max_retries: non_neg_integer(),
          retry_delay: non_neg_integer() | (non_neg_integer() -> non_neg_integer()),
          receive_timeout: pos_integer(),
          req_options: keyword()
        ]

  @type result :: {:ok, map()} | {:error, Error.t()}

  @doc """
  Sends a `GET` request and returns the decoded JSON object. An answer that is
  a bare JSON array comes back as `%{"data" => list}`.

  ## Examples

      ExXendit.Client.get("/v3/payments/py-1402feb0-bb79-47ae-9d1e-e69394d3949c",
        secret_key: cell_key
      )
      #=> {:ok, %{"payment_id" => "py-1402feb0-bb79-47ae-9d1e-e69394d3949c", ...}}
  """
  @spec get(String.t(), opts()) :: result()
  def get(path, opts \\ []), do: request(:get, path, nil, opts)

  @doc """
  Sends a `POST` request with a JSON body (`nil` for none). The idempotency
  key is required and goes into the `idempotency-key` header (see
  "Idempotency" in the module documentation for what Xendit does with it).

  ## Examples

      ExXendit.Client.post("/v3/payment_requests/pr-.../cancel", nil, "cancel-order-1001")
      #=> {:ok, %{"status" => "CANCELED", ...}}

      ExXendit.Client.post("/v3/refunds", %{"payment_id" => "py-..."}, "")
      #=> {:error, %ExXendit.Error{kind: :validation, code: "INVALID_IDEMPOTENCY_KEY"}}
  """
  @spec post(String.t(), map() | nil, String.t(), opts()) :: result()
  def post(path, body, idempotency_key, opts \\ []),
    do: write(:post, path, body, idempotency_key, opts)

  @doc """
  Sends a `PATCH` request with a JSON body. Like `post/4`, it requires an
  idempotency key.

  ## Examples

      ExXendit.Client.patch("/v2/accounts/5cafeb170a2b18519b1b8761", %{"email" => "new@example.com"}, "k-1")
      #=> {:ok, %{"id" => "5cafeb170a2b18519b1b8761", ...}}
  """
  @spec patch(String.t(), map(), String.t(), opts()) :: result()
  def patch(path, body, idempotency_key, opts \\ []),
    do: write(:patch, path, body, idempotency_key, opts)

  defp write(method, path, body, idempotency_key, opts)
       when is_binary(idempotency_key) and byte_size(idempotency_key) in 1..255 do
    request(method, path, body, Keyword.put(opts, :idempotency_key, idempotency_key))
  end

  defp write(_method, _path, _body, _idempotency_key, _opts) do
    {:error,
     Error.new(
       :validation,
       "INVALID_IDEMPOTENCY_KEY",
       "the idempotency key must be a string of 1 to 255 bytes"
     )}
  end

  defp request(method, path, body, opts) do
    case secret_key(opts) do
      {:ok, key} ->
        method
        |> build(path, body, key, opts)
        |> Req.request()
        |> result()

      :error ->
        {:error, Error.new(:authentication, "MISSING_SECRET_KEY", "no Xendit secret key given")}
    end
  end

  defp secret_key(opts) do
    case Keyword.get(opts, :secret_key) || Application.get_env(:ex_xendit, :secret_key) do
      key when is_binary(key) and key != "" -> {:ok, key}
      _ -> :error
    end
  end

  defp build(method, path, body, key, opts) do
    base_url =
      Keyword.get(opts, :base_url) || Application.get_env(:ex_xendit, :base_url) ||
        @default_base_url

    [
      method: method,
      base_url: base_url,
      url: path,
      auth: {:basic, key <> ":"},
      headers: headers(opts),
      params: Keyword.get(opts, :params, []),
      retry: retry(method),
      max_retries: Keyword.get(opts, :max_retries, 2),
      retry_delay: Keyword.get(opts, :retry_delay, &retry_delay/1),
      retry_log_level: false,
      receive_timeout: Keyword.get(opts, :receive_timeout, 30_000)
    ]
    |> Req.new()
    |> put_body(body)
    |> Req.merge(Keyword.get(opts, :req_options, []))
  end

  defp headers(opts) do
    [
      {"api-version", Keyword.get(opts, :api_version, @default_api_version)},
      {"for-user-id", Keyword.get(opts, :for_user_id)},
      {"with-split-rule", Keyword.get(opts, :with_split_rule)},
      {"idempotency-key", Keyword.get(opts, :idempotency_key)}
    ]
    |> Enum.filter(fn {_name, value} -> is_binary(value) end)
  end

  defp put_body(request, nil), do: request

  defp put_body(request, body) do
    request
    |> Req.Request.put_header("content-type", "application/json")
    |> Req.merge(body: Jason.encode!(body))
  end

  defp retry(:get) do
    fn _request, result ->
      case result do
        %Req.Response{status: status} -> status in @get_retry_statuses
        _exception -> true
      end
    end
  end

  defp retry(_write) do
    fn _request, result -> match?(%Req.Response{status: 429}, result) end
  end

  defp retry_delay(count), do: 500 * Integer.pow(2, count)

  defp result({:ok, %Req.Response{status: status, body: %{} = body}}) when status in 200..299,
    do: {:ok, body}

  # A few list endpoints answer with a bare JSON array.
  defp result({:ok, %Req.Response{status: status, body: body}})
       when status in 200..299 and is_list(body),
       do: {:ok, %{"data" => body}}

  defp result({:ok, %Req.Response{status: status, body: body}}) when status in 200..299 do
    {:error,
     %Error{
       kind: :invalid_response,
       code: "UNEXPECTED_BODY",
       message: "HTTP #{status} without a JSON object",
       status: status,
       raw: body
     }}
  end

  defp result({:ok, %Req.Response{status: status, body: body}}),
    do: {:error, Error.from_response(status, body)}

  defp result({:error, exception}),
    do: {:error, Error.new(:transport, "TRANSPORT_ERROR", Exception.message(exception))}
end
