defmodule ExXendit.PayoutTest do
  use ExUnit.Case, async: false

  alias ExXendit.Balance
  alias ExXendit.Error
  alias ExXendit.Payout
  alias ExXendit.Refund
  alias ExXendit.Test.Stub

  doctest ExXendit.Payout

  @id "po-00000000-0000-4000-8000-000000000001"

  defp sent do
    assert_received {:request, request}
    {request, request.body && Jason.decode!(request.body)}
  end

  defp params(
         details \\ %{source_currency: "PHP", destination_currency: "PHP", source_amount: 50_000}
       ) do
    %{
      reference_id: "wp034-unit-1",
      payout_details: details,
      recipient: %{
        type: "BUSINESS",
        business_name: "Example Clinic",
        relationship: "SUPPLIER",
        address: %{country: "PH"},
        account_details: %{
          currency: "PHP",
          account_country: "PH",
          account_holder_name: "Example Clinic",
          account_number: "09170000000",
          routing_type_1: "WALLET",
          routing_value_1: "PH_GCASH"
        }
      },
      source_of_fund: "BUSINESS_REVENUE",
      purpose_code: "MEDICAL"
    }
  end

  defp payout(extra \\ %{}) do
    Map.merge(
      %{
        "payout_id" => @id,
        "status" => "ACCEPTED",
        "reference_id" => "wp034-unit-1",
        "type" => "B2B",
        "processor_reference" => "p-1",
        "source_currency" => "PHP",
        "source_amount" => 50_000,
        "destination_currency" => "PHP",
        "destination_amount" => 50_000,
        "recipient" => %{"account_details" => %{"routing_value_1" => "PH_GCASH"}},
        "estimated_arrival_time" => "2026-12-26T12:05:00Z",
        "failure_code" => nil,
        "business_id" => "000000000000000000000001",
        "description" => "Weekly payout",
        "metadata" => %{"k" => "v"},
        "created" => "2026-12-26T12:00:00Z",
        "updated" => "2026-12-26T12:00:01Z"
      },
      extra
    )
  end

  describe "ExXendit.Payout" do
    test "create/3 sends minor units as they are, with api-version 2025-09-01" do
      response = payout()

      assert {:ok,
              %Payout{
                id: @id,
                reference_id: "wp034-unit-1",
                status: :accepted,
                source_amount: 50_000,
                source_currency: "PHP",
                destination_amount: 50_000,
                destination_currency: "PHP",
                failure_code: nil,
                channel: "PH_GCASH",
                type: "B2B",
                estimated_arrival_time: "2026-12-26T12:05:00Z",
                processor_reference: "p-1",
                business_id: "000000000000000000000001",
                description: "Weekly payout",
                metadata: %{"k" => "v"},
                created: "2026-12-26T12:00:00Z",
                updated: "2026-12-26T12:00:01Z",
                raw: ^response
              }} = Payout.create(params(), "wp034-unit-1", Stub.opts(200, response))

      assert {request, body} = sent()
      assert {request.method, request.url.path} == {:post, "/v3/payouts"}
      assert Req.Request.get_header(request, "api-version") == ["2025-09-01"]
      assert Req.Request.get_header(request, "idempotency-key") == ["wp034-unit-1"]

      assert body["payout_details"] == %{
               "source_currency" => "PHP",
               "destination_currency" => "PHP",
               "source_amount" => 50_000
             }

      assert body["recipient"]["account_details"]["routing_value_1"] == "PH_GCASH"
      refute Map.has_key?(body, "amount")
    end

    test "amounts must be positive integers in minor units" do
      for details <- [
            %{source_amount: 500.0},
            %{"destination_amount" => "500"},
            %{source_amount: 0},
            %{source_currency: "PHP"},
            nil,
            "x"
          ] do
        assert {:error, %Error{kind: :validation, code: "INVALID_AMOUNT"}} =
                 Payout.create(params(details), "k", Stub.opts(500, %{}))
      end

      assert {:error, %Error{code: "INVALID_PARAMS"}} = Payout.create("x", "k")
      refute_received {:request, _request}

      assert {:ok, %Payout{}} =
               Payout.create(
                 params(%{"destination_amount" => 100, "destination_currency" => "PHP"}),
                 "k",
                 Stub.opts(200, payout())
               )
    end

    test "get/2 and cancel/3" do
      assert {:ok, %Payout{status: :succeeded}} =
               Payout.get(@id, Stub.opts(200, payout(%{"status" => "SUCCEEDED"})))

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:get, "/v3/payouts/#{@id}"}
      assert Req.Request.get_header(request, "api-version") == ["2025-09-01"]

      assert {:ok, %Payout{status: :canceled}} =
               Payout.cancel(
                 @id,
                 "wp034-cancel-1",
                 Stub.opts(200, payout(%{"status" => "CANCELLED"}))
               )

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:post, "/v3/payouts/#{@id}/cancel"}
    end

    test "errors and bad ids" do
      assert {:error, %Error{code: "INVALID_ID"}} = Payout.get("a/b")
      assert {:error, %Error{code: "INVALID_ID"}} = Payout.cancel("a/b", "k")

      assert {:error, %Error{kind: :conflict, code: "DUPLICATE_ERROR", status: 409}} =
               Payout.create(params(), "k", Stub.opts(409, %{"error_code" => "DUPLICATE_ERROR"}))

      assert {:error, %Error{kind: :forbidden, code: "INELIGIBLE_TRANSACTION_STATUS"}} =
               Payout.cancel(
                 @id,
                 "k",
                 Stub.opts(403, %{"error_code" => "INELIGIBLE_TRANSACTION_STATUS"})
               )

      assert {:error, %Error{kind: :not_found}} =
               Payout.get(@id, Stub.opts(404, %{"error_code" => "DATA_NOT_FOUND"}))
    end

    test "from_map/1 takes anything and knows every status" do
      assert %Payout{id: nil, status: :unknown, source_amount: nil, channel: nil, metadata: nil} =
               Payout.from_map(%{"status" => "X", "source_amount" => 1.5, "recipient" => "x"})

      for {wire, status} <- [
            {"PENDING_COMPLIANCE_ASSESSMENT", :pending_compliance_assessment},
            {"ROUTING", :routing},
            {"REQUESTED", :requested},
            {"READY", :ready},
            {"LOCKED", :locked},
            {"FAILED", :failed},
            {"REJECTED", :rejected},
            {"COMPLIANCE_REJECTED", :rejected},
            {"EXPIRED", :expired},
            {"CANCELED", :canceled},
            {"REVERSED", :reversed}
          ] do
        assert %Payout{status: ^status} = Payout.from_map(%{"status" => wire})
      end
    end
  end

  describe "ExXendit.Balance" do
    test "get/2 answers minor units and sends the query" do
      assert {:ok, 124_123_150} = Balance.get("PHP", Stub.opts(200, %{"balance" => 1_241_231.5}))
      assert {request, nil} = sent()
      assert request.url.path == "/balance"

      assert {:ok, 100} =
               Balance.get("IDR", Stub.opts(200, %{"balance" => 100}, account_type: "HOLDING"))

      assert {:error, %Error{kind: :invalid_response, code: "UNEXPECTED_BODY"}} =
               Balance.get("PHP", Stub.opts(200, %{"balance" => "x"}))

      assert {:error, %Error{code: "FEATURE_NOT_AVAILABLE"}} =
               Balance.get("PHP", Stub.opts(400, %{"error_code" => "FEATURE_NOT_AVAILABLE"}))
    end
  end

  describe "ExXendit.Refund.list/2" do
    test "reads the bare array Xendit answers with" do
      response = [
        %{"refund_id" => "rfd-1", "reference_id" => "our-refund-1", "status" => "SUCCEEDED"},
        "x",
        %{"refund_id" => "rfd-2", "reference_id" => "our-refund-2", "status" => "PENDING"}
      ]

      assert {:ok,
              [
                %Refund{id: "rfd-1", reference_id: "our-refund-1", status: :succeeded},
                %Refund{id: "rfd-2", status: :pending}
              ]} = Refund.list("py-1", Stub.opts(200, response))

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:get, "/v3/refunds"}

      assert {:ok, []} = Refund.list("py-1", Stub.opts(200, []))
      assert {:error, %Error{code: "INVALID_ID"}} = Refund.list("a/b")
    end
  end
end
