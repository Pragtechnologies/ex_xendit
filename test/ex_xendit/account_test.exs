defmodule ExXendit.AccountTest do
  use ExUnit.Case, async: false

  alias ExXendit.Account
  alias ExXendit.Error
  alias ExXendit.PaymentRequest
  alias ExXendit.SplitRule
  alias ExXendit.Test.Stub

  doctest ExXendit.Account
  doctest ExXendit.SplitRule

  @id "00000000000000000000a001"

  defp sent do
    assert_received {:request, request}
    {request, request.body && Jason.decode!(request.body)}
  end

  describe "ExXendit.Account" do
    test "create/3 posts to the v3 path and reads the v3 shape" do
      response = %{
        "id" => @id,
        "name" => "Example Clinic",
        "email" => "owner@example.com",
        "status" => "REGISTERED",
        "identity" => %{"country_of_incorporation" => "PH", "entity_type" => "CORPORATION"},
        "created_at" => "2026-12-26T10:00:00Z",
        "updated_at" => "2026-12-26T10:00:01Z"
      }

      params = %{
        name: "Example Clinic",
        email: "owner@example.com",
        identity: %{country_of_incorporation: "PH", entity_type: "CORPORATION"}
      }

      assert {:ok,
              %Account{
                id: @id,
                name: "Example Clinic",
                email: "owner@example.com",
                status: :registered,
                kyc_status: nil,
                country: "PH",
                entity_type: "CORPORATION",
                type: nil,
                created: "2026-12-26T10:00:00Z",
                updated: "2026-12-26T10:00:01Z",
                raw: ^response
              }} = Account.create(params, "wp032-unit-1", Stub.opts(200, response))

      assert {request, body} = sent()
      assert {request.method, request.url.path} == {:post, "/v3/accounts"}
      assert Req.Request.get_header(request, "idempotency-key") == ["wp032-unit-1"]

      assert body == %{
               "name" => "Example Clinic",
               "email" => "owner@example.com",
               "identity" => %{"country_of_incorporation" => "PH", "entity_type" => "CORPORATION"}
             }

      assert {:error, %Error{code: "INVALID_PARAMS"}} =
               Account.create(nil, "k", Stub.opts(200, %{}))

      assert {:error, %Error{code: "INVALID_IDEMPOTENCY_KEY"}} =
               Account.create(%{}, "", Stub.opts(200, %{}))

      refusal = %{"error_code" => "INVALID_DATA_PROVIDED", "message" => "entity type"}

      assert {:error, %Error{kind: :validation, code: "INVALID_DATA_PROVIDED"}} =
               Account.create(%{}, "k", Stub.opts(400, refusal))
    end

    test "get/2 reads the v2 shape" do
      response = %{
        "id" => @id,
        "type" => "MANAGED",
        "email" => "owner@example.com",
        "public_profile" => %{"business_name" => "Example Clinic"},
        "country" => "PH",
        "status" => "LIVE",
        "created" => "2026-12-26T10:00:00Z",
        "updated" => "2026-12-26T10:00:01Z"
      }

      assert {:ok,
              %Account{
                id: @id,
                name: "Example Clinic",
                type: "MANAGED",
                country: "PH",
                status: :live,
                created: "2026-12-26T10:00:00Z",
                updated: "2026-12-26T10:00:01Z"
              }} =
               Account.get(@id, Stub.opts(200, response))

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:get, "/v2/accounts/" <> @id}
      assert {:error, %Error{kind: :not_found}} = Account.get(@id, Stub.opts(404, %{}))
      assert {:error, %Error{code: "INVALID_ID"}} = Account.get("a/b", Stub.opts(200, %{}))
    end

    test "list/1 sends the filters as query parameters" do
      response = %{
        "data" => [%{"id" => @id, "status" => "LIVE"}, "noise", %{"id" => "b", "status" => "NEW"}],
        "has_more" => true
      }

      assert {:ok,
              %{
                accounts: [%Account{id: @id, status: :live}, %Account{id: "b", status: :unknown}],
                has_more: true
              }} =
               Account.list(Stub.opts(200, response, params: [limit: 2, status: "LIVE"]))

      assert {request, nil} = sent()
      assert request.url.path == "/v2/accounts"
      assert URI.decode_query(request.url.query) == %{"limit" => "2", "status" => "LIVE"}

      assert {:ok, %{accounts: [], has_more: false}} = Account.list(Stub.opts(200, %{}))
      assert {:error, %Error{kind: :forbidden}} = Account.list(Stub.opts(403, %{}))
    end

    test "update/4 patches the v2 path" do
      assert {:ok, %Account{email: "new@example.com"}} =
               Account.update(
                 @id,
                 %{email: "new@example.com"},
                 "k",
                 Stub.opts(200, %{"id" => @id, "email" => "new@example.com"})
               )

      assert {request, %{"email" => "new@example.com"}} = sent()
      assert {request.method, request.url.path} == {:patch, "/v2/accounts/" <> @id}
      assert Req.Request.get_header(request, "idempotency-key") == ["k"]

      assert {:error, %Error{code: "INVALID_ID"}} =
               Account.update(nil, %{}, "k", Stub.opts(200, %{}))

      assert {:error, %Error{code: "INVALID_PARAMS"}} =
               Account.update(@id, [], "k", Stub.opts(200, %{}))

      assert {:error, %Error{code: "INVALID_IDEMPOTENCY_KEY"}} =
               Account.update(@id, %{}, nil, Stub.opts(200, %{}))

      assert {:error, %Error{kind: :not_found}} =
               Account.update(@id, %{}, "k", Stub.opts(404, %{}))
    end

    test "get_verification/2 acts for the sub-account" do
      response = %{"id" => "v-1", "status" => "AWAITING_RESUBMISSION", "business_id" => @id}

      assert {:ok,
              %Account{
                id: @id,
                kyc_status: :awaiting_resubmission,
                status: :unknown,
                raw: ^response
              }} =
               Account.get_verification(@id, Stub.opts(200, response))

      assert {request, nil} = sent()
      assert request.url.path == "/account_verification"
      assert Req.Request.get_header(request, "for-user-id") == [@id]

      for {status, atom} <- [
            {"PENDING_VERIFICATION", :pending_verification},
            {"VERIFICATION_IN_PROGRESS", :verification_in_progress},
            {"PASSED", :passed},
            {"FAILED", :failed},
            {"NEW", :unknown}
          ] do
        assert {:ok, %Account{kyc_status: ^atom}} =
                 Account.get_verification(@id, Stub.opts(200, %{"status" => status}))
      end

      assert {:ok, %Account{kyc_status: nil}} = Account.get_verification(@id, Stub.opts(200, %{}))

      assert {:error, %Error{kind: :not_found}} =
               Account.get_verification(@id, Stub.opts(404, %{}))

      assert {:error, %Error{code: "INVALID_ID"}} =
               Account.get_verification("", Stub.opts(200, %{}))
    end

    test "from_map/1 reads what it can from any map" do
      assert %Account{id: nil, name: nil, status: :unknown, kyc_status: nil, country: nil} =
               Account.from_map(%{
                 "id" => 1,
                 "identity" => "x",
                 "public_profile" => [],
                 "kyc" => "x",
                 "status" => 5
               })

      for status <-
            ~w(INVITED REGISTERED AWAITING_DOCS PENDING_VERIFICATION AWAITING_RESUBMISSION LIVE DECLINED DORMANT SUSPECTED SUSPENDED CLEARED CLOSED) do
        assert Account.from_map(%{"status" => status}).status ==
                 status |> String.downcase() |> String.to_atom()
      end
    end
  end

  describe "ExXendit.SplitRule" do
    test "create/3 sends major units and percentages, returns minor units and basis points" do
      response = %{
        "id" => "splitru_1",
        "name" => "Platform fee",
        "description" => "5.25% plus PHP 10.50",
        "routes" => [
          %{
            "percent_amount" => 5.25,
            "currency" => "PHP",
            "destination_account_id" => "platform",
            "reference_id" => "pct"
          },
          %{
            "flat_amount" => 10.5,
            "currency" => "PHP",
            "destination_account_id" => "platform",
            "reference_id" => "flat"
          },
          "noise"
        ],
        "metadata" => %{"a" => "b"},
        "created" => "2026-12-26T10:00:00Z",
        "updated" => "2026-12-26T10:00:00Z"
      }

      params = %{
        name: "Platform fee",
        description: "5.25% plus PHP 10.50",
        routes: [
          %{
            percent_bps: 525,
            currency: "PHP",
            destination_account_id: "platform",
            reference_id: "pct"
          },
          %{
            "flat_amount" => 1050,
            "currency" => "PHP",
            "destination_account_id" => "platform",
            "reference_id" => "flat"
          }
        ]
      }

      assert {:ok,
              %SplitRule{
                id: "splitru_1",
                name: "Platform fee",
                description: "5.25% plus PHP 10.50",
                metadata: %{"a" => "b"},
                routes: routes,
                raw: ^response
              }} =
               SplitRule.create(params, "wp032-unit-rule", Stub.opts(200, response))

      assert routes == [
               %{
                 flat_amount: nil,
                 percent_bps: 525,
                 currency: "PHP",
                 destination_account_id: "platform",
                 reference_id: "pct"
               },
               %{
                 flat_amount: 1050,
                 percent_bps: nil,
                 currency: "PHP",
                 destination_account_id: "platform",
                 reference_id: "flat"
               }
             ]

      assert {request, body} = sent()
      assert {request.method, request.url.path} == {:post, "/split_rules"}

      assert body["routes"] == [
               %{
                 "percent_amount" => 5.25,
                 "currency" => "PHP",
                 "destination_account_id" => "platform",
                 "reference_id" => "pct"
               },
               %{
                 "flat_amount" => 10.5,
                 "currency" => "PHP",
                 "destination_account_id" => "platform",
                 "reference_id" => "flat"
               }
             ]
    end

    test "create/3 refuses routes it cannot convert exactly" do
      route = %{currency: "PHP", destination_account_id: "p", reference_id: "r"}

      for routes <- [
            nil,
            [],
            "x",
            [route],
            [Map.put(route, :percent_bps, 5.25)],
            [Map.put(route, :percent_bps, 0)],
            [Map.put(route, :percent_bps, 10_000)],
            [Map.put(route, :flat_amount, 10.5)],
            [Map.put(route, :flat_amount, 0)],
            [Map.merge(route, %{flat_amount: 100, percent_bps: 100})],
            [%{flat_amount: 100, destination_account_id: "p"}],
            [Map.put(route, :flat_amount, 100), "x"],
            [%Error{kind: :server, message: "m"}]
          ] do
        assert {:error, %Error{kind: :validation, code: "INVALID_ROUTES"}} =
                 SplitRule.create(%{name: "n", routes: routes}, "k", Stub.opts(200, %{}))
      end

      assert {:error, %Error{code: "INVALID_PARAMS"}} =
               SplitRule.create("x", "k", Stub.opts(200, %{}))

      assert {:error, %Error{code: "INVALID_IDEMPOTENCY_KEY"}} =
               SplitRule.create(
                 %{routes: [Map.put(route, :flat_amount, 100)]},
                 nil,
                 Stub.opts(200, %{})
               )

      refute_received {:request, _}

      refusal = %{"error_code" => "INVALID_FEE_AMOUNT", "message" => "fee"}

      assert {:error, %Error{code: "INVALID_FEE_AMOUNT"}} =
               SplitRule.create(
                 %{routes: [Map.put(route, :flat_amount, 100)]},
                 "k",
                 Stub.opts(400, refusal)
               )
    end

    test "get/2" do
      assert {:ok,
              %SplitRule{id: "splitru_1", routes: [], metadata: nil, created: "c", updated: "u"}} =
               SplitRule.get(
                 "splitru_1",
                 Stub.opts(200, %{
                   "id" => "splitru_1",
                   "routes" => "x",
                   "created_at" => "c",
                   "updated_at" => "u"
                 })
               )

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:get, "/split_rules/splitru_1"}
      assert {:error, %Error{kind: :not_found}} = SplitRule.get("splitru_1", Stub.opts(404, %{}))
      assert {:error, %Error{code: "INVALID_ID"}} = SplitRule.get("../x", Stub.opts(200, %{}))
    end

    test "a payment request carries the rule and the sub-account as headers" do
      opts = Stub.opts(201, %{}, for_user_id: @id, with_split_rule: "splitru_1")

      assert {:ok, _} =
               PaymentRequest.create(
                 %{reference_id: "r", currency: "PHP", amount: 100},
                 "k",
                 opts
               )

      assert {request, _body} = sent()
      assert Req.Request.get_header(request, "for-user-id") == [@id]
      assert Req.Request.get_header(request, "with-split-rule") == ["splitru_1"]
    end
  end
end
