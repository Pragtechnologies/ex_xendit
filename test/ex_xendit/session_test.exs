defmodule ExXendit.SessionTest do
  use ExUnit.Case, async: false

  alias ExXendit.Error
  alias ExXendit.Payment
  alias ExXendit.PaymentRequest
  alias ExXendit.PaymentToken
  alias ExXendit.Refund
  alias ExXendit.Session
  alias ExXendit.SplitRule
  alias ExXendit.Subscription
  alias ExXendit.Test.Stub

  doctest ExXendit.Session
  doctest ExXendit.PaymentToken

  @session "ps-0000000000000000000000a1"
  @token "pt-00000000-0000-4000-8000-000000000001"

  defp sent do
    assert_received {:request, request}
    {request, request.body && Jason.decode!(request.body)}
  end

  defp session(extra \\ %{}) do
    Map.merge(
      %{
        "payment_session_id" => @session,
        "reference_id" => "wp033-unit-1",
        "customer_id" => "cust-1",
        "session_type" => "PAY",
        "mode" => "PAYMENT_LINK",
        "currency" => "PHP",
        "amount" => 1250.5,
        "country" => "PH",
        "status" => "ACTIVE",
        "payment_link_url" => "https://xen.to/example",
        "components_sdk_key" => nil,
        "expires_at" => "2026-12-26T12:30:00Z",
        "business_id" => "000000000000000000000001",
        "description" => "Consultation",
        "metadata" => %{"k" => "v"},
        "created" => "2026-12-26T12:00:00Z",
        "updated" => "2026-12-26T12:00:00Z"
      },
      extra
    )
  end

  describe "ExXendit.Session" do
    test "create/3 sends major units for the amount and the items" do
      response = session()

      params = %{
        reference_id: "wp033-unit-1",
        session_type: "PAY",
        mode: "PAYMENT_LINK",
        currency: "PHP",
        country: "PH",
        amount: 125_050,
        customer_id: "cust-1",
        allowed_payment_channels: ["CARDS"],
        items: [
          %{
            reference_id: "consult",
            type: "DIGITAL_SERVICE",
            name: "Consultation",
            net_unit_amount: 130_050,
            quantity: 1,
            category: "HEALTH"
          },
          %{
            "reference_id" => "discount",
            "type" => "FEE",
            "name" => "Discount",
            "net_unit_amount" => -5000,
            "quantity" => 1,
            "category" => "DISCOUNT"
          }
        ]
      }

      assert {:ok,
              %Session{
                id: @session,
                reference_id: "wp033-unit-1",
                status: :active,
                session_type: "PAY",
                mode: "PAYMENT_LINK",
                amount: 125_050,
                currency: "PHP",
                country: "PH",
                payment_link_url: "https://xen.to/example",
                components_sdk_key: nil,
                payment_id: nil,
                payment_request_id: nil,
                payment_token_id: nil,
                recurring_plan_id: nil,
                customer_id: "cust-1",
                expires_at: "2026-12-26T12:30:00Z",
                business_id: "000000000000000000000001",
                description: "Consultation",
                metadata: %{"k" => "v"},
                created: "2026-12-26T12:00:00Z",
                updated: "2026-12-26T12:00:00Z",
                raw: ^response
              }} = Session.create(params, "wp033-unit-1", Stub.opts(201, response))

      assert {request, body} = sent()
      assert {request.method, request.url.path} == {:post, "/sessions"}
      assert Req.Request.get_header(request, "idempotency-key") == ["wp033-unit-1"]
      assert request.body =~ ~s("amount":1250.50)
      assert request.body =~ ~s("net_unit_amount":1300.50)
      assert request.body =~ ~s("net_unit_amount":-50)
      assert body["allowed_payment_channels"] == ["CARDS"]
      assert body["session_type"] == "PAY"
    end

    test "a SAVE session has amount 0; Components mode gives an SDK key" do
      response =
        session(%{
          "session_type" => "SAVE",
          "mode" => "COMPONENTS",
          "amount" => 0,
          "payment_link_url" => nil,
          "components_sdk_key" => "synthetic-components-key"
        })

      assert {:ok, %Session{amount: 0, components_sdk_key: "synthetic-components-key"}} =
               Session.create(
                 %{
                   reference_id: "wp033-unit-2",
                   session_type: "SAVE",
                   mode: "COMPONENTS",
                   currency: "PHP",
                   country: "PH",
                   amount: 0,
                   components_configuration: %{origins: ["https://app.example.com"]}
                 },
                 "wp033-unit-2",
                 Stub.opts(201, response)
               )

      assert {_request, body} = sent()
      assert body["amount"] == 0
      assert body["components_configuration"] == %{"origins" => ["https://app.example.com"]}
    end

    test "items must be maps with integer amounts" do
      base = %{reference_id: "r", currency: "PHP", amount: 100}

      for items <- [[%{net_unit_amount: 10.5}], [%{name: "x"}], ["x"]] do
        assert {:error, %Error{kind: :validation, code: "INVALID_ITEMS"}} =
                 Session.create(Map.put(base, :items, items), "k", Stub.opts(500, %{}))
      end

      refute_received {:request, _request}
    end

    test "get/2 reads a completed session with the latest ids as fallback" do
      response =
        session(%{
          "status" => "COMPLETED",
          "payment_id" => "py-1",
          "latest_payment_request_id" => "pr-1",
          "latest_payment_token_id" => @token,
          "recurring_plan_id" => "repl_1",
          "metadata" => "x"
        })

      assert {:ok,
              %Session{
                status: :completed,
                payment_id: "py-1",
                payment_request_id: "pr-1",
                payment_token_id: @token,
                recurring_plan_id: "repl_1",
                metadata: nil
              }} = Session.get(@session, Stub.opts(200, response))

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:get, "/sessions/#{@session}"}
    end

    test "cancel/3 posts without a body" do
      assert {:ok, %Session{status: :canceled}} =
               Session.cancel(
                 @session,
                 "wp033-cancel-1",
                 Stub.opts(200, session(%{"status" => "CANCELED"}))
               )

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:post, "/sessions/#{@session}/cancel"}
    end

    test "errors and bad ids" do
      assert {:error, %Error{kind: :validation, code: "INVALID_ID"}} = Session.get("../x")
      assert {:error, %Error{code: "INVALID_ID"}} = Session.cancel("a/b", "k")

      assert {:error, %Error{kind: :not_found, code: "NOT_FOUND"}} =
               Session.get(
                 @session,
                 Stub.opts(404, %{"error_code" => "NOT_FOUND", "message" => "Session not found"})
               )

      assert {:error, %Error{code: "INVALID_SESSION_STATUS", status: 422}} =
               Session.cancel(
                 @session,
                 "k",
                 Stub.opts(422, %{"error_code" => "INVALID_SESSION_STATUS", "message" => "x"})
               )

      assert {:error, %Error{code: "INVALID_PARAMS"}} = Session.create("x", "k")
    end

    test "from_map/1 takes anything" do
      assert %Session{id: nil, status: :unknown, amount: nil} =
               Session.from_map(%{"status" => "NEW", "amount" => "x", "currency" => 1})

      assert %Session{status: :expired} = Session.from_map(%{"status" => "EXPIRED"})
    end
  end

  describe "card numbers never pass through the library" do
    @card %{card_number: "0000000000000000", expiry_month: "12", expiry_year: "2030"}

    test "every request builder refuses card data, at any depth, before any call" do
      refused = fn result ->
        assert {:error, %Error{kind: :validation, code: "CARD_DATA_NOT_ALLOWED"}} = result
      end

      stub = Stub.opts(500, %{})
      props = %{channel_properties: %{card_details: @card}}

      refused.(Session.create(Map.merge(%{currency: "PHP", amount: 1}, props), "k", stub))
      refused.(PaymentRequest.create(Map.merge(%{currency: "PHP", amount: 1}, props), "k", stub))
      refused.(PaymentRequest.create(%{"channel_properties" => %{"cvn" => "000"}}, "k", stub))
      refused.(PaymentRequest.create(%{metadata: [%{a: [%{"cvv" => "000"}]}]}, "k", stub))
      refused.(PaymentRequest.create(%{card_number: "0000000000000000"}, "k", stub))
      refused.(Payment.capture("py-1", %{amount: 1, currency: "PHP", x: @card}, "k", stub))
      refused.(Refund.create(%{payment_id: "py-1", note: %{cvn: "1"}}, "k", stub))
      refused.(SplitRule.create(%{name: "x", routes: [], card_details: %{}}, "k", stub))
      refused.(Subscription.create(%{currency: "PHP", amount: 1, x: @card}, "k", stub))
      refused.(Subscription.update("repl_1", %{metadata: @card}, "k", stub))
      refused.(Subscription.update_cycle("repl_1", "recy_1", %{metadata: @card}, "k", stub))

      refute_received {:request, _request}
    end

    test "there is no function that creates a payment token" do
      Code.ensure_loaded!(PaymentToken)
      refute function_exported?(PaymentToken, :create, 2)
      refute function_exported?(PaymentToken, :create, 3)
    end
  end

  describe "ExXendit.PaymentToken" do
    defp token(extra \\ %{}) do
      Map.merge(
        %{
          "payment_token_id" => @token,
          "business_id" => "000000000000000000000001",
          "reference_id" => "wp033-unit-1",
          "customer_id" => "cust-1",
          "country" => "PH",
          "currency" => "PHP",
          "channel_code" => "CARDS",
          "channel_properties" => %{
            "card_details" => %{
              "type" => "CREDIT",
              "issuer" => "EXAMPLE BANK",
              "country" => "PH",
              "network" => "VISA",
              "fingerprint" => "f-1",
              "masked_card_number" => "400000XXXXXX1091",
              "expiry_year" => "2030",
              "expiry_month" => "12"
            }
          },
          "actions" => [
            %{"type" => "REDIRECT_CUSTOMER", "descriptor" => "WEB_URL", "value" => "https://x"}
          ],
          "status" => "ACTIVE",
          "failure_code" => nil,
          "description" => "Saved card",
          "metadata" => %{"k" => "v"},
          "created" => "2026-12-26T12:00:00Z",
          "updated" => "2026-12-26T12:00:01Z"
        },
        extra
      )
    end

    test "get/2 reads a card token" do
      response = token()

      assert {:ok,
              %PaymentToken{
                id: @token,
                reference_id: "wp033-unit-1",
                status: :active,
                channel_code: "CARDS",
                card: %{
                  masked_number: "400000XXXXXX1091",
                  network: "VISA",
                  type: "CREDIT",
                  issuer: "EXAMPLE BANK",
                  country: "PH",
                  expiry_month: "12",
                  expiry_year: "2030",
                  fingerprint: "f-1"
                },
                actions: [%{type: "REDIRECT_CUSTOMER", descriptor: "WEB_URL", value: "https://x"}],
                customer_id: "cust-1",
                country: "PH",
                currency: "PHP",
                failure_code: nil,
                business_id: "000000000000000000000001",
                description: "Saved card",
                metadata: %{"k" => "v"},
                created: "2026-12-26T12:00:00Z",
                updated: "2026-12-26T12:00:01Z",
                raw: ^response
              }} = PaymentToken.get(@token, Stub.opts(200, response))

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:get, "/v3/payment_tokens/#{@token}"}
      assert Req.Request.get_header(request, "api-version") == ["2024-11-11"]
    end

    test "cancel/3 posts without a body" do
      assert {:ok, %PaymentToken{status: :canceled}} =
               PaymentToken.cancel(
                 @token,
                 "wp033-remove-card-1",
                 Stub.opts(200, token(%{"status" => "CANCELED"}))
               )

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:post, "/v3/payment_tokens/#{@token}/cancel"}
    end

    test "errors and bad ids" do
      assert {:error, %Error{code: "INVALID_ID"}} = PaymentToken.get("a b")
      assert {:error, %Error{code: "INVALID_ID"}} = PaymentToken.cancel("", "k")

      assert {:error, %Error{kind: :not_found, code: "DATA_NOT_FOUND"}} =
               PaymentToken.get(@token, Stub.opts(404, %{"error_code" => "DATA_NOT_FOUND"}))

      assert {:error, %Error{code: "INELIGIBLE_TRANSACTION_STATUS"}} =
               PaymentToken.cancel(
                 @token,
                 "k",
                 Stub.opts(400, %{"error_code" => "INELIGIBLE_TRANSACTION_STATUS"})
               )
    end

    test "from_map/1 takes anything; a token without card details has no card" do
      assert %PaymentToken{id: nil, status: :unknown, card: nil, actions: [], metadata: nil} =
               PaymentToken.from_map(%{
                 "status" => 1,
                 "channel_properties" => "x",
                 "actions" => 1
               })

      for {wire, status} <- [
            {"REQUIRES_ACTION", :requires_action},
            {"PENDING", :pending},
            {"FAILED", :failed},
            {"EXPIRED", :expired}
          ] do
        assert %PaymentToken{status: ^status} = PaymentToken.from_map(%{"status" => wire})
      end
    end

    test "a saved card is charged through a payment request" do
      response = %{
        "payment_request_id" => "pr-1",
        "reference_id" => "wp033-charge-1",
        "status" => "SUCCEEDED",
        "request_amount" => 1250,
        "currency" => "PHP",
        "payment_token_id" => @token,
        "latest_payment_id" => "py-1"
      }

      assert {:ok, %Payment{status: :succeeded, amount: 125_000}} =
               PaymentRequest.create(
                 %{
                   reference_id: "wp033-charge-1",
                   payment_token_id: @token,
                   country: "PH",
                   currency: "PHP",
                   amount: 125_000,
                   channel_properties: %{
                     card_on_file_type: "MERCHANT_UNSCHEDULED",
                     transaction_sequence: "SUBSEQUENT"
                   }
                 },
                 "wp033-charge-1",
                 Stub.opts(201, response)
               )

      assert {request, body} = sent()
      assert request.url.path == "/v3/payment_requests"

      assert body == %{
               "reference_id" => "wp033-charge-1",
               "payment_token_id" => @token,
               "type" => "PAY",
               "country" => "PH",
               "currency" => "PHP",
               "request_amount" => 1250,
               "channel_properties" => %{
                 "card_on_file_type" => "MERCHANT_UNSCHEDULED",
                 "transaction_sequence" => "SUBSEQUENT"
               }
             }
    end
  end
end
