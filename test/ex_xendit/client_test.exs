defmodule ExXendit.ClientTest do
  use ExUnit.Case, async: false

  alias ExXendit.Client
  alias ExXendit.Error
  alias ExXendit.Test.Stub

  defp header(request, name), do: Req.Request.get_header(request, name)

  describe "what is sent" do
    test "key, base URL and versions given per call" do
      opts =
        Stub.opts(200, %{"ok" => true},
          secret_key: "cell-key",
          base_url: "https://xendit.example.com",
          api_version: "2099-01-01",
          for_user_id: "sub-1",
          with_split_rule: "sr-1"
        )

      assert {:ok, %{"ok" => true}} = Client.get("/v3/payments/py-1", opts)
      assert_received {:request, request}

      assert URI.to_string(request.url) == "https://xendit.example.com/v3/payments/py-1"
      assert request.method == :get
      assert header(request, "authorization") == ["Basic " <> Base.encode64("cell-key:")]
      assert header(request, "api-version") == ["2099-01-01"]
      assert header(request, "for-user-id") == ["sub-1"]
      assert header(request, "with-split-rule") == ["sr-1"]
      assert header(request, "idempotency-key") == []
    end

    test "app config is the fallback, with the default API version" do
      opts = Stub.opts(200, %{}) |> Keyword.delete(:secret_key)

      assert {:ok, %{}} = Client.post("/v3/refunds", %{"a" => 1}, "key-1", opts)
      assert_received {:request, request}

      configured = Application.fetch_env!(:ex_xendit, :secret_key)
      assert request.url.host == "api.xendit.co"
      assert header(request, "authorization") == ["Basic " <> Base.encode64(configured <> ":")]
      assert header(request, "api-version") == ["2024-11-11"]
      assert header(request, "idempotency-key") == ["key-1"]
      assert header(request, "content-type") == ["application/json"]
      assert Jason.decode!(request.body) == %{"a" => 1}
    end

    test "the default base URL when none is configured" do
      base_url = Application.get_env(:ex_xendit, :base_url)
      Application.delete_env(:ex_xendit, :base_url)
      on_exit(fn -> Application.put_env(:ex_xendit, :base_url, base_url) end)

      assert {:ok, _} = Client.get("/v3/payments/py-1", Stub.opts(200, %{}))
      assert_received {:request, request}
      assert request.url.host == "api.xendit.co"
    end

    test "a PATCH sends the body and the idempotency key" do
      assert {:ok, _} =
               Client.patch("/v2/accounts/a-1", %{"a" => 1}, "key-1", Stub.opts(200, %{}))

      assert_received {:request, request}
      assert request.method == :patch
      assert header(request, "idempotency-key") == ["key-1"]
      assert Jason.decode!(request.body) == %{"a" => 1}

      assert {:error, %Error{code: "INVALID_IDEMPOTENCY_KEY"}} =
               Client.patch("/v2/accounts/a-1", %{}, nil, Stub.opts(200, %{}))
    end

    test "a POST without a body has none" do
      assert {:ok, _} = Client.post("/v3/payments/py-1/cancel", nil, "key-1", Stub.opts(200, %{}))
      assert_received {:request, request}
      assert request.body == nil
    end
  end

  describe "what is refused before calling" do
    test "a write without a usable idempotency key" do
      for key <- ["", nil, :key, 1, String.duplicate("k", 256)] do
        assert {:error, %Error{kind: :validation, code: "INVALID_IDEMPOTENCY_KEY"}} =
                 Client.post("/v3/refunds", %{}, key, Stub.opts(200, %{}))
      end

      refute_received {:request, _}
    end

    test "a call without a secret key" do
      key = Application.get_env(:ex_xendit, :secret_key)
      Application.delete_env(:ex_xendit, :secret_key)
      on_exit(fn -> Application.put_env(:ex_xendit, :secret_key, key) end)

      assert {:error, %Error{kind: :authentication, code: "MISSING_SECRET_KEY"}} =
               Client.get("/v3/payments/py-1")

      assert {:error, %Error{kind: :authentication, code: "MISSING_SECRET_KEY"}} =
               Client.post("/v3/refunds", %{}, "key-1")

      assert {:error, %Error{kind: :authentication, code: "MISSING_SECRET_KEY"}} =
               Client.patch("/v2/accounts/a-1", %{}, "key-1")

      assert {:error, %Error{kind: :authentication}} =
               Client.get("/v3/payments/py-1", secret_key: "")
    end
  end

  describe "errors" do
    test "Xendit's error body becomes an Error" do
      body = %{"error_code" => "DATA_NOT_FOUND", "message" => "Payment not found"}

      assert {:error,
              %Error{
                kind: :not_found,
                code: "DATA_NOT_FOUND",
                message: "Payment not found",
                status: 404,
                retryable?: false,
                raw: ^body
              }} = Client.get("/v3/payments/py-1", Stub.opts(404, body))
    end

    test "every status has a kind" do
      for {status, kind, retryable?} <- [
            {400, :validation, false},
            {401, :authentication, false},
            {403, :forbidden, false},
            {409, :conflict, false},
            {418, :invalid_response, false},
            {429, :rate_limited, true},
            {500, :server, true},
            {502, :server, true},
            {503, :unavailable, true}
          ] do
        assert {:error, %Error{kind: ^kind, status: ^status, retryable?: ^retryable?}} =
                 Client.post("/v3/refunds", %{}, "k", Stub.opts(status, %{}, max_retries: 0))
      end
    end

    test "a temporary 400 is retryable, a body that is not JSON still gives an Error" do
      body = %{"error_code" => "REFUND_TEMPORARILY_UNAVAILABLE", "message" => 42}

      assert {:error, %Error{kind: :validation, retryable?: true, message: "HTTP 400"}} =
               Client.post("/v3/refunds", %{}, "k", Stub.opts(400, body))

      assert {:error, %Error{kind: :server, code: nil, message: "HTTP 500", raw: "<html>"}} =
               Client.post("/v3/refunds", %{}, "k", Stub.opts(500, "<html>"))
    end

    test "a 2xx that is not a JSON object" do
      assert {:error, %Error{kind: :invalid_response, code: "UNEXPECTED_BODY", status: 200}} =
               Client.get("/v3/payments/py-1", Stub.opts(200, "ok"))
    end

    test "no response at all" do
      opts = Stub.sequence([%Req.TransportError{reason: :timeout}], max_retries: 0)

      assert {:error, %Error{kind: :transport, status: nil, retryable?: true, message: message}} =
               Client.get("/v3/payments/py-1", opts)

      assert message =~ "timeout"
    end

    test "an error never holds the secret key" do
      opts = Stub.opts(401, %{"error_code" => "INVALID_API_KEY", "message" => "Invalid key"})
      assert {:error, error} = Client.get("/v3/payments/py-1", opts)
      refute inspect(error) =~ "stub-key"
    end
  end

  describe "retries" do
    test "a GET is retried after a transport error and after a 503" do
      opts = Stub.sequence([%Req.TransportError{reason: :closed}, {503, %{}}, {200, %{"a" => 1}}])

      assert {:ok, %{"a" => 1}} = Client.get("/v3/payments/py-1", opts)
      assert_received {:request, _}
      assert_received {:request, _}
      assert_received {:request, _}
    end

    test "a GET gives up after max_retries" do
      assert {:error, %Error{kind: :unavailable}} =
               Client.get("/v3/payments/py-1", Stub.opts(503, %{}, max_retries: 1))

      assert_received {:request, _}
      assert_received {:request, _}
      refute_received {:request, _}
    end

    test "a GET is not retried after a 404" do
      assert {:error, %Error{kind: :not_found}} =
               Client.get("/v3/payments/py-1", Stub.opts(404, %{}))

      assert_received {:request, _}
      refute_received {:request, _}
    end

    test "a POST is retried only after a 429" do
      opts = Stub.sequence([{429, %{}}, {200, %{"a" => 1}}])
      assert {:ok, %{"a" => 1}} = Client.post("/v3/refunds", %{}, "k", opts)
      assert_received {:request, _}
      assert_received {:request, _}

      for response <- [{500, %{}}, {503, %{}}, %Req.TransportError{reason: :closed}] do
        assert {:error, %Error{retryable?: true}} =
                 Client.post("/v3/refunds", %{}, "k", Stub.sequence([response, {200, %{}}]))

        assert_received {:request, _}
        refute_received {:request, _}
      end
    end

    test "the default delay doubles" do
      opts = Stub.sequence([{503, %{}}, {200, %{}}]) |> Keyword.delete(:retry_delay)
      started = System.monotonic_time(:millisecond)
      assert {:ok, _} = Client.get("/v3/payments/py-1", opts)
      assert System.monotonic_time(:millisecond) - started >= 450
    end
  end
end
