defmodule ExXendit.SubscriptionTest do
  use ExUnit.Case, async: false

  alias ExXendit.Error
  alias ExXendit.Subscription
  alias ExXendit.Subscription.Cycle
  alias ExXendit.Test.Stub

  doctest ExXendit.Subscription
  doctest ExXendit.Subscription.Cycle

  @plan "repl_00000000-0000-4000-8000-000000000001"
  @cycle "recy_00000000-0000-4000-8000-000000000001"
  @token "pt-00000000-0000-4000-8000-000000000001"
  @cycle_path "/recurring/plans/#{@plan}/cycles/#{@cycle}"

  defp sent do
    assert_received {:request, request}
    {request, request.body && Jason.decode!(request.body)}
  end

  defp plan(extra \\ %{}) do
    Map.merge(
      %{
        "id" => @plan,
        "reference_id" => "wp033-unit-plan-1",
        "customer_id" => "cust-1",
        "status" => "PENDING",
        "currency" => "PHP",
        "amount" => 4999,
        "country" => "PH",
        "schedule" => %{"interval" => "MONTH", "interval_count" => 1},
        "payment_tokens" => [%{"payment_token_id" => @token, "rank" => 1}, "x"],
        "payment_session_id" => nil,
        "immediate_payment" => false,
        "failed_cycle_action" => "STOP",
        "recurring_cycle_count" => 0,
        "failure_code" => nil,
        "description" => "Network plan",
        "metadata" => %{"k" => "v"},
        "created" => "2026-12-26T12:00:00Z",
        "updated" => "2026-12-26T12:00:01Z"
      },
      extra
    )
  end

  defp cycle(extra \\ %{}) do
    Map.merge(
      %{
        "id" => @cycle,
        "type" => "SCHEDULED",
        "reference_id" => "wp033-unit-plan-1",
        "plan_id" => @plan,
        "customer_id" => "cust-1",
        "cycle_number" => 1,
        "status" => "SCHEDULED",
        "attempt_count" => 0,
        "forced_attempt_count" => 0,
        "attempt_details" => [],
        "scheduled_timestamp" => "2027-01-01T00:00:00Z",
        "currency" => "PHP",
        "amount" => 4999,
        "metadata" => %{"k" => "v"},
        "created" => "2026-12-26T12:00:00Z",
        "updated" => "2026-12-26T12:00:01Z"
      },
      extra
    )
  end

  describe "plans" do
    test "create/3 sends api-version 2026-01-01 and major units" do
      response = plan()

      params = %{
        reference_id: "wp033-unit-plan-1",
        customer_id: "cust-1",
        currency: "PHP",
        amount: 499_900,
        schedule: %{interval: "MONTH", interval_count: 1, anchor_date: "2027-01-01T00:00:00Z"},
        payment_tokens: [%{payment_token_id: @token, rank: 1}],
        failed_cycle_action: "STOP"
      }

      assert {:ok,
              %Subscription{
                id: @plan,
                reference_id: "wp033-unit-plan-1",
                customer_id: "cust-1",
                status: :pending,
                amount: 499_900,
                currency: "PHP",
                country: "PH",
                schedule: %{"interval" => "MONTH", "interval_count" => 1},
                payment_tokens: [%{payment_token_id: @token, rank: 1}],
                payment_session_id: nil,
                immediate_payment: false,
                failed_cycle_action: "STOP",
                recurring_cycle_count: 0,
                failure_code: nil,
                description: "Network plan",
                metadata: %{"k" => "v"},
                created: "2026-12-26T12:00:00Z",
                updated: "2026-12-26T12:00:01Z",
                raw: ^response
              }} = Subscription.create(params, "wp033-plan-1", Stub.opts(202, response))

      assert {request, body} = sent()
      assert {request.method, request.url.path} == {:post, "/recurring/plans"}
      assert Req.Request.get_header(request, "api-version") == ["2026-01-01"]
      assert Req.Request.get_header(request, "idempotency-key") == ["wp033-plan-1"]
      assert body["amount"] == 4999
      assert body["payment_tokens"] == [%{"payment_token_id" => @token, "rank" => 1}]
      assert body["schedule"]["anchor_date"] == "2027-01-01T00:00:00Z"
    end

    test "create/3 needs an amount; the caller can pick another api version" do
      assert {:error, %Error{kind: :validation, code: "INVALID_AMOUNT"}} =
               Subscription.create(%{currency: "PHP"}, "k", Stub.opts(500, %{}))

      refute_received {:request, _request}

      assert {:ok, %Subscription{}} =
               Subscription.get(@plan, Stub.opts(200, plan(), api_version: "2099-01-01"))

      assert {request, nil} = sent()
      assert Req.Request.get_header(request, "api-version") == ["2099-01-01"]
    end

    test "get/2" do
      assert {:ok, %Subscription{status: :active}} =
               Subscription.get(@plan, Stub.opts(200, plan(%{"status" => "ACTIVE"})))

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:get, "/recurring/plans/#{@plan}"}
      assert Req.Request.get_header(request, "api-version") == ["2026-01-01"]
    end

    test "update/4 patches; the currency converts the amount and is not sent" do
      assert {:ok, %Subscription{amount: 599_950}} =
               Subscription.update(
                 @plan,
                 %{amount: 599_950, currency: "PHP", description: "New price"},
                 "wp033-price-2",
                 Stub.opts(200, plan(%{"amount" => 5999.5}))
               )

      assert {request, body} = sent()
      assert {request.method, request.url.path} == {:patch, "/recurring/plans/#{@plan}"}
      assert request.body =~ ~s("amount":5999.50)
      assert Map.keys(body) == ["amount", "description"]
    end

    test "deactivate/3 posts without a body" do
      assert {:ok, %Subscription{status: :inactive}} =
               Subscription.deactivate(
                 @plan,
                 "wp033-stop-1",
                 Stub.opts(200, plan(%{"status" => "INACTIVE"}))
               )

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:post, "/recurring/plans/#{@plan}/deactivate"}
    end

    test "errors and bad ids" do
      assert {:error, %Error{code: "INVALID_ID"}} = Subscription.get("a/b")
      assert {:error, %Error{code: "INVALID_ID"}} = Subscription.update("a/b", %{}, "k")
      assert {:error, %Error{code: "INVALID_ID"}} = Subscription.deactivate("a/b", "k")
      assert {:error, %Error{code: "INVALID_ID"}} = Subscription.list_cycles("a/b")
      assert {:error, %Error{code: "INVALID_ID"}} = Subscription.get_cycle(@plan, "a/b")
      assert {:error, %Error{code: "INVALID_ID"}} = Subscription.get_cycle("a/b", @cycle)
      assert {:error, %Error{code: "INVALID_ID"}} = Subscription.cancel_cycle("a/b", @cycle, "k")

      assert {:error, %Error{code: "INVALID_ID"}} =
               Subscription.force_attempt_cycle(@plan, "a/b", "k")

      assert {:error, %Error{code: "INVALID_ID"}} =
               Subscription.update_cycle(@plan, "a/b", %{}, "k")

      assert {:error, %Error{code: "INVALID_ID"}} =
               Subscription.simulate_cycle("a/b", @cycle, 100, "PHP", "k")

      assert {:error, %Error{kind: :validation, code: "INVALID_PAYMENT_TOKEN_ID", status: 400}} =
               Subscription.create(
                 %{currency: "PHP", amount: 100},
                 "k",
                 Stub.opts(400, %{"error_code" => "INVALID_PAYMENT_TOKEN_ID", "message" => "x"})
               )

      assert {:error, %Error{kind: :not_found, code: "DATA_NOT_FOUND"}} =
               Subscription.get(@plan, Stub.opts(404, %{"error_code" => "DATA_NOT_FOUND"}))
    end

    test "from_map/1 takes anything" do
      assert %Subscription{
               status: :unknown,
               amount: nil,
               schedule: nil,
               payment_tokens: [],
               immediate_payment: nil,
               recurring_cycle_count: nil,
               metadata: nil
             } =
               Subscription.from_map(%{
                 "status" => "X",
                 "schedule" => 1,
                 "payment_tokens" => "x",
                 "immediate_payment" => "yes",
                 "recurring_cycle_count" => "3",
                 "metadata" => []
               })

      assert %Subscription{status: :requires_action, payment_tokens: [%{rank: nil}]} =
               Subscription.from_map(%{
                 "status" => "REQUIRES_ACTION",
                 "payment_tokens" => [%{"rank" => "1"}]
               })
    end
  end

  describe "cycles" do
    test "list_cycles/2 pages with query params" do
      response = %{"data" => [cycle(), "x", cycle(%{"cycle_number" => 2})], "has_more" => true}

      assert {:ok,
              %{
                cycles: [%Cycle{cycle_number: 1}, %Cycle{cycle_number: 2}],
                has_more: true,
                next_token: nil,
                prev_token: nil
              }} =
               Subscription.list_cycles(
                 @plan,
                 Stub.opts(200, response, params: [limit: 2, after_id: @cycle])
               )

      assert {request, nil} = sent()
      assert request.url.path == "/recurring/plans/#{@plan}/cycles"
      assert Req.Request.get_header(request, "api-version") == ["2026-01-01"]

      assert {:ok, %{cycles: [], has_more: false}} =
               Subscription.list_cycles(@plan, Stub.opts(200, %{}))

      assert {:ok, %{cycles: [], has_more: true, next_token: "n", prev_token: "p"}} =
               Subscription.list_cycles(
                 @plan,
                 Stub.opts(200, %{"data" => [], "next_token" => "n", "prev_token" => "p"})
               )
    end

    test "get_cycle/3 reads every field" do
      response =
        cycle(%{
          "status" => "RETRYING",
          "attempt_count" => 1,
          "attempt_details" => [
            %{
              "attempt_number" => 1,
              "type" => "INITIAL",
              "status" => "FAILED",
              "payment_id" => "py-1",
              "payment_token_id" => @token,
              "failure_code" => "INSUFFICIENT_BALANCE",
              "next_retry_timestamp" => "2027-01-02T00:00:00Z",
              "created" => "2027-01-01T00:00:10Z"
            },
            "x"
          ]
        })

      assert {:ok,
              %Cycle{
                id: @cycle,
                plan_id: @plan,
                reference_id: "wp033-unit-plan-1",
                customer_id: "cust-1",
                type: "SCHEDULED",
                cycle_number: 1,
                status: :retrying,
                amount: 499_900,
                currency: "PHP",
                scheduled_at: "2027-01-01T00:00:00Z",
                attempt_count: 1,
                forced_attempt_count: 0,
                attempts: [
                  %{
                    attempt_number: 1,
                    type: "INITIAL",
                    status: "FAILED",
                    payment_id: "py-1",
                    payment_token_id: @token,
                    failure_code: "INSUFFICIENT_BALANCE",
                    next_retry_at: "2027-01-02T00:00:00Z",
                    created: "2027-01-01T00:00:10Z"
                  }
                ],
                metadata: %{"k" => "v"},
                created: "2026-12-26T12:00:00Z",
                updated: "2026-12-26T12:00:01Z",
                raw: ^response
              }} = Subscription.get_cycle(@plan, @cycle, Stub.opts(200, response))

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:get, @cycle_path}
    end

    test "update_cycle/5 patches and keeps the currency" do
      assert {:ok, %Cycle{amount: 250_000}} =
               Subscription.update_cycle(
                 @plan,
                 @cycle,
                 %{amount: 250_000, currency: "PHP", scheduled_timestamp: "2027-01-05T00:00:00Z"},
                 "wp033-cycle-edit-1",
                 Stub.opts(200, cycle(%{"amount" => 2500}))
               )

      assert {request, body} = sent()
      assert {request.method, request.url.path} == {:patch, @cycle_path}

      assert body == %{
               "amount" => 2500,
               "currency" => "PHP",
               "scheduled_timestamp" => "2027-01-05T00:00:00Z"
             }
    end

    test "cancel_cycle/4 and force_attempt_cycle/4 post without a body" do
      assert {:ok, %Cycle{status: :canceled}} =
               Subscription.cancel_cycle(
                 @plan,
                 @cycle,
                 "wp033-skip-1",
                 Stub.opts(200, cycle(%{"status" => "CANCELLED"}))
               )

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:post, @cycle_path <> "/cancel"}

      assert {:ok, %Cycle{forced_attempt_count: 1, status: :pending}} =
               Subscription.force_attempt_cycle(
                 @plan,
                 @cycle,
                 "wp033-force-1",
                 Stub.opts(200, cycle(%{"status" => "PENDING", "forced_attempt_count" => 1}))
               )

      assert {request, nil} = sent()
      assert {request.method, request.url.path} == {:post, @cycle_path <> "/force_attempt"}
    end

    test "simulate_cycle/6 sends the amount in major units, without the currency" do
      assert {:ok, %Cycle{status: :succeeded}} =
               Subscription.simulate_cycle(
                 @plan,
                 @cycle,
                 499_900,
                 "PHP",
                 "wp033-simulate-1",
                 Stub.opts(200, cycle(%{"status" => "SUCCEEDED"}))
               )

      assert {request, body} = sent()
      assert {request.method, request.url.path} == {:post, @cycle_path <> "/simulate"}
      assert body == %{"amount" => 4999}

      assert {:error, %Error{code: "INVALID_AMOUNT"}} =
               Subscription.simulate_cycle(@plan, @cycle, 49.99, "PHP", "k", Stub.opts(500, %{}))

      assert {:error, %Error{kind: :forbidden, code: "INELIGIBLE_CYCLE_REQUEST"}} =
               Subscription.simulate_cycle(
                 @plan,
                 @cycle,
                 100,
                 "PHP",
                 "k",
                 Stub.opts(403, %{"error_code" => "INELIGIBLE_CYCLE_REQUEST"})
               )
    end

    test "Cycle.from_map/1 takes anything" do
      assert %Cycle{status: :unknown, amount: nil, cycle_number: nil, attempts: [], metadata: nil} =
               Cycle.from_map(%{
                 "status" => "X",
                 "cycle_number" => "1",
                 "attempt_details" => "x",
                 "metadata" => 1
               })

      assert %Cycle{status: :canceled} = Cycle.from_map(%{"status" => "CANCELED"})
      assert %Cycle{status: :failed} = Cycle.from_map(%{"status" => "FAILED"})

      assert %Cycle{attempts: [%{attempt_number: nil}]} =
               Cycle.from_map(%{"attempt_details" => [%{"attempt_number" => "1"}]})
    end
  end
end
