defmodule ExXendit.PaymentRequestTest do
  use ExUnit.Case, async: false

  alias ExXendit.Error
  alias ExXendit.Payment
  alias ExXendit.PaymentRequest
  alias ExXendit.Refund
  alias ExXendit.Test.Stub

  doctest ExXendit.Payment
  doctest ExXendit.Refund

  @pr "pr-00000000-0000-4000-8000-000000000001"
  @py "py-00000000-0000-4000-8000-000000000001"

  defp sent do
    assert_received {:request, request}
    {request.method, request.url.path, request.body && Jason.decode!(request.body)}
  end

  describe "create/3" do
    test "sends major units, returns minor units" do
      response = %{
        "payment_request_id" => @pr,
        "reference_id" => "wp031-unit-1",
        "status" => "REQUIRES_ACTION",
        "request_amount" => 1250.5,
        "currency" => "PHP",
        "channel_code" => "GCASH",
        "actions" => [
          %{
            "type" => "REDIRECT_CUSTOMER",
            "descriptor" => "WEB_URL",
            "value" => "https://pay.example.com/w"
          },
          %{
            "type" => "REDIRECT_CUSTOMER",
            "descriptor" => "DEEPLINK_URL",
            "value" => "https://pay.example.com/d"
          },
          "noise"
        ],
        "metadata" => %{"order" => "1001"}
      }

      params = %{
        reference_id: "wp031-unit-1",
        currency: "PHP",
        amount: 125_050,
        channel_code: "GCASH",
        channel_properties: %{success_return_url: "https://example.com/ok"}
      }

      assert {:ok, %Payment{} = payment} =
               PaymentRequest.create(params, "wp031-unit-1", Stub.opts(201, response))

      assert {:post, "/v3/payment_requests", body} = sent()
      assert body["request_amount"] == 1250.5
      assert body["type"] == "PAY"
      assert body["channel_properties"] == %{"success_return_url" => "https://example.com/ok"}
      refute Map.has_key?(body, "amount")

      assert payment.object == :payment_request
      assert payment.id == @pr
      assert payment.payment_request_id == @pr
      assert payment.payment_id == nil
      assert payment.status == :requires_action
      assert payment.amount == 125_050
      assert payment.captured_amount == nil
      assert payment.metadata == %{"order" => "1001"}
      assert payment.raw == response
      assert length(payment.actions) == 2
      assert Payment.redirect_url(payment) == "https://pay.example.com/w"
      assert Payment.redirect_url(payment, "DEEPLINK_URL") == "https://pay.example.com/d"
      assert Payment.redirect_url(payment, "QR_STRING") == nil
    end

    test "string keys, a given type and no amount are sent as they are" do
      params = %{"reference_id" => "r", "currency" => "PHP", "type" => "PAY_AND_SAVE"}
      assert {:ok, _} = PaymentRequest.create(params, "k", Stub.opts(201, %{}))
      assert {:post, _, %{"type" => "PAY_AND_SAVE", "currency" => "PHP"} = body} = sent()
      refute Map.has_key?(body, "request_amount")
    end

    test "refuses floats, negative amounts, a missing currency and a missing key" do
      for params <- [
            %{currency: "PHP", amount: 12.5},
            %{currency: "PHP", amount: -1},
            %{currency: "PHP", amount: "100"},
            %{amount: 100}
          ] do
        assert {:error, %Error{kind: :validation, code: "INVALID_AMOUNT"}} =
                 PaymentRequest.create(params, "k", Stub.opts(201, %{}))
      end

      for params <- [nil, [], "x", %Error{kind: :server, message: "m"}] do
        assert {:error, %Error{kind: :validation, code: "INVALID_PARAMS"}} =
                 PaymentRequest.create(params, "k", Stub.opts(201, %{}))
      end

      assert {:error, %Error{code: "INVALID_IDEMPOTENCY_KEY"}} =
               PaymentRequest.create(%{currency: "PHP", amount: 1}, nil, Stub.opts(201, %{}))

      refute_received {:request, _}
    end

    test "Xendit's refusal is an Error" do
      body = %{"error_code" => "API_VALIDATION_ERROR", "message" => "channel_code is invalid"}

      assert {:error, %Error{kind: :validation, code: "API_VALIDATION_ERROR", status: 400}} =
               PaymentRequest.create(%{currency: "PHP", amount: 1}, "k", Stub.opts(400, body))
    end
  end

  test "get/2, cancel/3 and simulate/4" do
    paid = %{"payment_request_id" => @pr, "latest_payment_id" => @py, "status" => "SUCCEEDED"}

    assert {:ok, %Payment{object: :payment_request, payment_id: @py, status: :succeeded}} =
             PaymentRequest.get(@pr, Stub.opts(200, paid))

    assert {:get, "/v3/payment_requests/" <> @pr, nil} = sent()

    assert {:ok, %Payment{status: :canceled}} =
             PaymentRequest.cancel(@pr, "k", Stub.opts(200, %{"status" => "CANCELED"}))

    assert {:post, "/v3/payment_requests/" <> @pr <> "/cancel", nil} = sent()

    assert {:ok, %Payment{id: @pr, payment_request_id: @pr, status: :pending}} =
             PaymentRequest.simulate(
               @pr,
               %{amount: 125_000, currency: "PHP"},
               "k",
               Stub.opts(200, %{"status" => "PENDING", "message" => "wait for the webhook"})
             )

    assert {:post, "/v3/payment_requests/" <> @pr <> "/simulate", %{"amount" => 1250} = body} =
             sent()

    refute Map.has_key?(body, "currency")

    assert {:error, %Error{code: "INVALID_AMOUNT"}} =
             PaymentRequest.simulate(@pr, %{}, "k", Stub.opts(200, %{}))

    assert {:error, %Error{code: "INVALID_IDEMPOTENCY_KEY"}} =
             PaymentRequest.cancel(@pr, "", Stub.opts(200, %{}))
  end

  test "an id that could change the path is refused" do
    for id <- ["", "../refunds", "pr-1/cancel", "pr-1?x=1", nil, 1, String.duplicate("a", 65)] do
      assert {:error, %Error{kind: :validation, code: "INVALID_ID"}} =
               PaymentRequest.get(id, Stub.opts(200, %{}))

      assert {:error, %Error{code: "INVALID_ID"}} =
               PaymentRequest.cancel(id, "k", Stub.opts(200, %{}))

      assert {:error, %Error{code: "INVALID_ID"}} =
               PaymentRequest.simulate(
                 id,
                 %{amount: 1, currency: "PHP"},
                 "k",
                 Stub.opts(200, %{})
               )

      assert {:error, %Error{code: "INVALID_ID"}} = Payment.get(id, Stub.opts(200, %{}))
      assert {:error, %Error{code: "INVALID_ID"}} = Payment.cancel(id, "k", Stub.opts(200, %{}))

      assert {:error, %Error{code: "INVALID_ID"}} =
               Payment.capture(id, %{amount: 1, currency: "PHP"}, "k", Stub.opts(200, %{}))

      assert {:error, %Error{code: "INVALID_ID"}} = Refund.get(id, Stub.opts(200, %{}))
    end

    refute_received {:request, _}
  end

  describe "ExXendit.Payment" do
    test "get/2, capture/4 and cancel/3" do
      payment = %{
        "payment_id" => @py,
        "payment_request_id" => @pr,
        "status" => "SUCCEEDED",
        "request_amount" => 1250,
        "currency" => "PHP",
        "captures" => [%{"capture_amount" => 1000}, %{"capture_amount" => 250.5}, %{"x" => 1}, 7]
      }

      assert {:ok,
              %Payment{
                object: :payment,
                id: @py,
                payment_id: @py,
                amount: 125_000,
                captured_amount: 125_050
              }} =
               Payment.get(@py, Stub.opts(200, payment))

      assert {:get, "/v3/payments/" <> @py, nil} = sent()

      assert {:ok, %Payment{status: :succeeded}} =
               Payment.capture(
                 @py,
                 %{amount: 125_050, currency: "PHP"},
                 "k",
                 Stub.opts(200, payment)
               )

      assert {:post, "/v3/payments/" <> @py <> "/capture", %{"capture_amount" => 1250.5} = body} =
               sent()

      assert map_size(body) == 1

      assert {:error, %Error{code: "INVALID_AMOUNT"}} =
               Payment.capture(@py, %{currency: "PHP"}, "k", Stub.opts(200, %{}))

      assert {:ok, %Payment{status: :canceled}} =
               Payment.cancel(@py, "k", Stub.opts(200, Map.put(payment, "status", "CANCELED")))

      assert {:post, "/v3/payments/" <> @py <> "/cancel", nil} = sent()
      assert {:error, %Error{kind: :not_found}} = Payment.get(@py, Stub.opts(404, %{}))
    end

    test "from_map/1 reads what it can from any map" do
      assert %Payment{
               status: :unknown,
               amount: nil,
               actions: [],
               captured_amount: nil,
               metadata: nil
             } =
               Payment.from_map(%{
                 "status" => "SOMETHING_NEW",
                 "request_amount" => "12",
                 "currency" => 7,
                 "actions" => "x",
                 "metadata" => []
               })

      assert %Payment{object: :payment, captured_amount: nil} =
               Payment.from_map(%{"payment_id" => "py-1", "captures" => "x", "currency" => "PHP"})

      for status <-
            ~w(ACCEPTING_PAYMENTS REQUIRES_ACTION AUTHORIZED PENDING SUCCEEDED FAILED CANCELED EXPIRED) do
        assert Payment.from_map(%{"status" => status}).status ==
                 status |> String.downcase() |> String.to_atom()
      end
    end
  end

  describe "ExXendit.Refund" do
    test "create/3: a partial refund sends major units and no currency" do
      response = %{
        "refund_id" => "rfd-1",
        "payment_id" => @py,
        "reference_id" => "wp031-unit-refund",
        "status" => "PENDING",
        "amount" => 500.25,
        "currency" => "PHP",
        "reason" => "REQUESTED_BY_CUSTOMER",
        "metadata" => %{"a" => "b"}
      }

      params = %{
        payment_id: @py,
        reference_id: "wp031-unit-refund",
        reason: "REQUESTED_BY_CUSTOMER",
        amount: 50_025,
        currency: "PHP"
      }

      assert {:ok,
              %Refund{
                id: "rfd-1",
                payment_id: @py,
                status: :pending,
                amount: 50_025,
                currency: "PHP",
                metadata: %{"a" => "b"},
                raw: ^response
              }} =
               Refund.create(params, "wp031-unit-refund", Stub.opts(200, response))

      assert {:post, "/v3/refunds", body} = sent()

      assert body == %{
               "payment_id" => @py,
               "reference_id" => "wp031-unit-refund",
               "reason" => "REQUESTED_BY_CUSTOMER",
               "amount" => 500.25
             }
    end

    test "create/3: a full refund sends no amount" do
      assert {:ok, %Refund{status: :unknown, amount: nil}} =
               Refund.create(
                 %{payment_id: @py, reference_id: "r", reason: "OTHERS"},
                 "k",
                 Stub.opts(200, %{})
               )

      assert {:post, "/v3/refunds", body} = sent()
      refute Map.has_key?(body, "amount")

      assert {:error, %Error{code: "INVALID_AMOUNT"}} =
               Refund.create(%{payment_id: @py, amount: 10}, "k", Stub.opts(200, %{}))

      assert {:error, %Error{code: "INVALID_IDEMPOTENCY_KEY"}} =
               Refund.create(%{payment_id: @py}, :k, Stub.opts(200, %{}))

      body = %{"error_code" => "REFUND_AMOUNT_EXCEEDED", "message" => "too much"}

      assert {:error, %Error{kind: :validation, code: "REFUND_AMOUNT_EXCEEDED"}} =
               Refund.create(%{payment_id: @py}, "k", Stub.opts(400, body))
    end

    test "get/2" do
      assert {:ok, %Refund{id: "rfd-1", status: :failed, failure_code: "INSUFFICIENT_BALANCE"}} =
               Refund.get(
                 "rfd-1",
                 Stub.opts(200, %{
                   "refund_id" => "rfd-1",
                   "status" => "FAILED",
                   "failure_code" => "INSUFFICIENT_BALANCE"
                 })
               )

      assert {:get, "/v3/refunds/rfd-1", nil} = sent()
      assert {:error, %Error{kind: :not_found}} = Refund.get("rfd-1", Stub.opts(404, %{}))
    end
  end
end
