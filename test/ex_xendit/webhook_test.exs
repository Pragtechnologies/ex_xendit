defmodule ExXendit.WebhookTest do
  use ExUnit.Case, async: true

  alias ExXendit.Account
  alias ExXendit.Error
  alias ExXendit.Payment
  alias ExXendit.Refund
  alias ExXendit.Webhook
  alias ExXendit.Webhook.Event
  alias ExXendit.Webhook.SplitPayment

  doctest ExXendit.Webhook

  # Synthetic: not a token of any Xendit account.
  @token "synthetic-callback-token-0001"

  defp fixture(name), do: File.read!("test/fixtures/webhooks/#{name}.json")
  defp headers(token \\ @token), do: [{"x-callback-token", token}]

  describe "verify_token/2" do
    test "accepts the right token only" do
      assert :ok = Webhook.verify_token(@token, @token)

      for wrong <- [
            "",
            "x",
            @token <> "x",
            String.slice(@token, 0..-2//1),
            String.upcase(@token),
            nil,
            1,
            [@token]
          ] do
        assert {:error, %Error{kind: :invalid_token, code: "INVALID_CALLBACK_TOKEN"}} =
                 Webhook.verify_token(wrong, @token)
      end
    end

    test "refuses everything when no token is configured" do
      for expected <- [nil, "", :token] do
        assert {:error, %Error{kind: :invalid_token}} = Webhook.verify_token("", expected)
        assert {:error, %Error{kind: :invalid_token}} = Webhook.verify_token(@token, expected)
      end
    end
  end

  describe "construct_event/3" do
    test "a wrong or missing token is refused before the body is read" do
      body = fixture("payment_capture")

      for headers <- [
            headers("wrong"),
            [],
            %{},
            nil,
            [{"x-callback-token", ""}],
            [{"x-callback-token", nil}],
            "x",
            [1 | 2]
          ] do
        assert {:error, %Error{kind: :invalid_token}} =
                 Webhook.construct_event(body, headers, callback_token: @token)
      end

      assert {:error, %Error{kind: :invalid_token}} =
               Webhook.construct_event("not json", headers("wrong"), callback_token: @token)
    end

    test "the right token: payment.capture is parsed into a Payment" do
      assert {:ok,
              %Event{type: :payment_capture, name: "payment.capture", data: %Payment{} = payment} =
                event} =
               Webhook.construct_event(fixture("payment_capture"), headers(),
                 callback_token: @token
               )

      assert event.id == "payment.capture:py-00000000-0000-4000-8000-000000000001:SUCCEEDED"
      assert event.business_id == "000000000000000000000001"
      assert event.created == "2026-12-26T07:28:23.731Z"
      assert event.api_version == nil
      assert payment.object == :payment
      assert payment.status == :succeeded
      assert payment.amount == 125_050
      assert payment.captured_amount == 125_050
      assert payment.currency == "PHP"
      assert payment.channel_code == "GCASH"
      assert payment.payment_request_id == "pr-00000000-0000-4000-8000-000000000001"
    end

    test "header names in any case, values as lists, headers as a map, the token from app config" do
      Application.put_env(:ex_xendit, :callback_token, @token)
      on_exit(fn -> Application.delete_env(:ex_xendit, :callback_token) end)
      body = fixture("payment_failure")

      for headers <- [
            [{"X-Callback-Token", @token}],
            [{:other, 1}, {"X-CALLBACK-TOKEN", [@token]}],
            %{"x-callback-token" => @token}
          ] do
        assert {:ok,
                %Event{
                  type: :payment_failure,
                  data: %Payment{
                    status: :failed,
                    failure_code: "USER_DECLINED_PAYMENT",
                    amount: 30_000
                  }
                }} =
                 Webhook.construct_event(body, headers)
      end
    end

    test "without any configured token nothing is accepted" do
      assert {:error, %Error{kind: :invalid_token}} =
               Webhook.construct_event(fixture("payment_capture"), headers())
    end

    test "a repeated webhook-id is reported as a duplicate" do
      {:ok, seen} = Agent.start_link(fn -> MapSet.new() end)

      seen? = fn id ->
        Agent.get_and_update(seen, &{MapSet.member?(&1, id), MapSet.put(&1, id)})
      end

      headers = [{"webhook-id", "wh-0001"} | headers()]
      opts = [callback_token: @token, seen?: seen?]

      assert {:ok, %Event{id: "wh-0001"}} =
               Webhook.construct_event(fixture("refund_succeeded"), headers, opts)

      assert {:duplicate, %Event{id: "wh-0001", type: :refund_succeeded}} =
               Webhook.construct_event(fixture("refund_succeeded"), headers, opts)

      # Without the header the key comes from the event itself.
      assert {:ok, %Event{id: id}} =
               Webhook.construct_event(fixture("refund_failed"), headers(), opts)

      assert id == "refund.failed:rfd-00000000-0000-4000-8000-000000000002:FAILED"

      assert {:duplicate, %Event{id: ^id}} =
               Webhook.construct_event(fixture("refund_failed"), headers(), opts)
    end
  end

  describe "parse/1" do
    test "refund events become Refunds" do
      assert {:ok,
              %Event{
                type: :refund_succeeded,
                api_version: "v3",
                data: %Refund{status: :succeeded, amount: 50_000, currency: "PHP"}
              }} =
               Webhook.parse(fixture("refund_succeeded"))

      assert {:ok,
              %Event{
                type: :refund_failed,
                data: %Refund{
                  status: :failed,
                  amount: 75_025,
                  failure_code: "INSUFFICIENT_BALANCE"
                }
              }} =
               Webhook.parse(fixture("refund_failed"))
    end

    test "account events become Accounts, with the KYC status in the dedup key" do
      assert {:ok,
              %Event{
                type: :account_verification,
                id: id,
                data: %Account{id: "00000000000000000000a001", kyc_status: :passed}
              }} =
               Webhook.parse(fixture("account_verification"))

      assert id == "account.verification:00000000000000000000a001:PASSED"

      assert {:ok,
              %Event{
                type: :account_suspended,
                id: id,
                data:
                  %Account{status: :suspended, name: "Example Clinic", email: "owner@example.com"} =
                    account
              }} =
               Webhook.parse(fixture("account_suspended"))

      assert id == "account.suspended:00000000000000000000a001:SUSPENDED"
      assert account.raw["reason"] == "FRAUD_PROMO_ABUSE"
    end

    test "split.payment becomes a SplitPayment" do
      assert {:ok,
              %Event{
                type: :split_payment,
                data: %SplitPayment{
                  split_rule_id: "splitru_00000000-0000-4000-8000-000000000001",
                  reference_id: "platform-fee",
                  payment_id: "py-00000000-0000-4000-8000-000000000001",
                  payment_reference_id: "wp032-fixture-1",
                  source_account_id: "00000000000000000000a001",
                  destination_account_id: "000000000000000000000001",
                  status: :completed,
                  amount: 6565,
                  currency: "PHP",
                  failure_code: nil
                }
              }} = Webhook.parse(fixture("split_payment"))

      assert {:ok,
              %Event{
                data: %SplitPayment{
                  status: :failed,
                  failure_code: "INSUFFICIENT_BALANCE",
                  amount: nil
                }
              }} =
               Webhook.parse(%{
                 "event" => "split.payment",
                 "data" => %{"status" => "FAILED", "failure_code" => "INSUFFICIENT_BALANCE"}
               })

      assert {:ok, %Event{data: %SplitPayment{status: :unknown}}} =
               Webhook.parse(%{"event" => "split.payment", "data" => %{}})
    end

    test "session and payment token events" do
      assert {:ok,
              %Event{
                id: "payment_session.completed:ps-0000000000000000000000a1:COMPLETED",
                type: :payment_session_completed,
                data: %ExXendit.Session{
                  status: :completed,
                  amount: 125_050,
                  payment_id: "py-00000000-0000-4000-8000-000000000001",
                  payment_token_id: "pt-00000000-0000-4000-8000-000000000001"
                }
              }} = Webhook.parse(fixture("payment_session_completed"))

      assert {:ok,
              %Event{
                id: "payment_token.activation:pt-00000000-0000-4000-8000-000000000001:ACTIVE",
                type: :payment_token_activation,
                data: %ExXendit.PaymentToken{
                  status: :active,
                  card: %{masked_number: "400000XXXXXX1091", network: "VISA"}
                }
              }} = Webhook.parse(fixture("payment_token_activation"))

      for {name, type} <- [
            {"payment_session.expired", :payment_session_expired},
            {"payment_token.failure", :payment_token_failure},
            {"payment_token.expiry", :payment_token_expiry}
          ] do
        assert {:ok, %Event{type: ^type, name: ^name}} =
                 Webhook.parse(%{"event" => name, "data" => %{"status" => "X"}})
      end
    end

    test "subscription events; a cycle's attempt count is in the dedup key" do
      assert {:ok,
              %Event{
                id: "recurring.plan.activated:repl_00000000-0000-4000-8000-000000000001:ACTIVE",
                type: :recurring_plan_activated,
                api_version: "2026-01-01",
                data: %ExXendit.Subscription{status: :active, amount: 499_900}
              }} = Webhook.parse(fixture("recurring_plan_activated"))

      assert {:ok,
              %Event{
                id:
                  "recurring.cycle.retrying:recy_00000000-0000-4000-8000-000000000001:RETRYING:1:0",
                type: :recurring_cycle_retrying,
                data: %ExXendit.Subscription.Cycle{
                  status: :retrying,
                  attempt_count: 1,
                  attempts: [%{failure_code: "INSUFFICIENT_BALANCE"}]
                }
              }} = Webhook.parse(fixture("recurring_cycle_retrying"))

      second =
        "recurring_cycle_retrying"
        |> fixture()
        |> Jason.decode!()
        |> put_in(["data", "attempt_count"], 2)

      assert {:ok, %Event{id: id}} = Webhook.parse(second)
      assert String.ends_with?(id, ":RETRYING:2:0")

      for {name, type} <- [
            {"recurring.plan.inactivated", :recurring_plan_inactivated},
            {"recurring.cycle.created", :recurring_cycle_created},
            {"recurring.cycle.succeeded", :recurring_cycle_succeeded},
            {"recurring.cycle.failed", :recurring_cycle_failed},
            {"recurring.cycle.force_attempt_failed", :recurring_cycle_force_attempt_failed}
          ] do
        assert {:ok, %Event{type: ^type, name: ^name}} =
                 Webhook.parse(%{"event" => name, "data" => %{"id" => "x", "status" => "X"}})
      end
    end

    test "payout events become Payouts" do
      assert {:ok,
              %Event{
                id: "v3_payout.failed:po-00000000-0000-4000-8000-000000000001:FAILED",
                type: :payout_failed,
                data: %ExXendit.Payout{
                  status: :failed,
                  failure_code: "INVALID_DESTINATION",
                  source_amount: 50_000,
                  channel: "PH_GCASH"
                }
              }} = Webhook.parse(fixture("payout_failed"))

      for {name, type} <- [
            {"v3_payout.succeeded", :payout_succeeded},
            {"v3_payout.reversed", :payout_reversed},
            {"v3_payout.rejected", :payout_rejected},
            {"v3_payout.pending_compliance", :payout_pending_compliance}
          ] do
        assert {:ok, %Event{type: ^type, name: ^name}} =
                 Webhook.parse(%{"event" => name, "data" => %{"payout_id" => "po-1"}})
      end
    end

    test "a decoded map works like the raw body, for every known event" do
      for {name, type} <- [
            {"payment.capture", :payment_capture},
            {"payment.authorization", :payment_authorization},
            {"payment.failure", :payment_failure},
            {"payment.expiry", :payment_expiry},
            {"payment_request.expiry", :payment_request_expiry},
            {"refund.succeeded", :refund_succeeded},
            {"refund.failed", :refund_failed},
            {"account.verification", :account_verification},
            {"account.suspected", :account_suspected},
            {"account.suspended", :account_suspended},
            {"account.cleared", :account_cleared},
            {"split.payment", :split_payment}
          ] do
        assert {:ok, %Event{type: ^type, name: ^name}} =
                 Webhook.parse(%{"event" => name, "data" => %{}})
      end
    end

    test "an unknown event type is an error value" do
      for name <- [
            "payout.succeeded",
            "payment.refunded",
            "",
            String.duplicate("x", 5000)
          ] do
        assert {:error, %Error{kind: :unknown_event, code: code, raw: %{"event" => ^name}}} =
                 Webhook.parse(%{"event" => name, "data" => %{}})

        assert String.length(code) <= 100
      end
    end

    test "anything that is not an event is an invalid payload" do
      for body <- [
            "",
            "null",
            "[]",
            "{}",
            ~s({"event":"payment.capture"}),
            ~s({"event":"payment.capture","data":[]}),
            ~s({"event":1,"data":{}}),
            ~s({"event":"payment.capture","data":{}),
            nil,
            1,
            [],
            %{},
            :a,
            {1, 2},
            <<255, 254>>
          ] do
        assert {:error, %Error{kind: :invalid_payload, code: "INVALID_WEBHOOK_PAYLOAD"}} =
                 Webhook.parse(body)
      end
    end
  end

  describe "never a crash (property-style, fixed seed)" do
    setup do
      :rand.seed(:exsss, {31, 3, 2026})
      :ok
    end

    defp term(depth) do
      leaves = [
        fn -> nil end,
        fn -> :rand.uniform(2_000_000_000) - 1_000_000_000 end,
        fn -> (:rand.uniform() - 0.5) * 1.0e12 end,
        fn -> :rand.bytes(:rand.uniform(12)) end,
        fn ->
          Enum.random(~w(PHP IDR SUCCEEDED payment.capture refund.failed py-1 1e400) ++ [""])
        end,
        fn -> :rand.uniform(2) == 1 end,
        fn -> 1.0e300 end,
        fn -> -1 end
      ]

      nested = [
        fn -> for _ <- 1..:rand.uniform(3), do: term(depth + 1) end,
        fn -> Map.new(1..:rand.uniform(4), fn _ -> {key(), term(depth + 1)} end) end,
        fn -> Map.new(1..:rand.uniform(4), fn _ -> {key(), term(depth + 1)} end) end
      ]

      Enum.random(if(depth > 3, do: leaves, else: leaves ++ nested)).()
    end

    defp key do
      Enum.random(
        ~w(event data status currency kyc id split_rule_id identity public_profile request_amount amount captures capture_amount actions type
        descriptor value payment_id payment_request_id latest_payment_id refund_id metadata business_id created api_version x)
      )
    end

    defp result_ok?(result) do
      match?({:ok, %Event{id: id, type: type}} when is_binary(id) and is_atom(type), result) or
        match?({:duplicate, %Event{}}, result) or
        match?(
          {:error, %Error{kind: kind}}
          when kind in [:invalid_token, :invalid_payload, :unknown_event],
          result
        )
    end

    test "random terms as body, headers and token" do
      for _ <- 1..3000 do
        body = term(0)
        assert result_ok?(Webhook.parse(body))
        assert result_ok?(Webhook.construct_event(body, term(0), callback_token: term(3)))

        assert result_ok?(
                 Webhook.construct_event(
                   body,
                   [{"x-callback-token", @token}, {"webhook-id", term(3)}],
                   callback_token: @token
                 )
               )
      end
    end

    test "random envelopes around random data" do
      for _ <- 1..3000 do
        data = Map.new(1..8, fn _ -> {key(), term(1)} end)

        name =
          Enum.random(~w(payment.capture payment.failure refund.succeeded refund.failed
            account.verification account.suspended split.payment nope))

        body = %{"event" => name, "data" => data, "created" => term(3), "business_id" => term(3)}

        assert result_ok?(Webhook.parse(body))

        case Webhook.parse(body) do
          {:ok, %Event{data: %{amount: amount}}} -> assert is_nil(amount) or is_integer(amount)
          {:ok, %Event{data: %Account{status: status}}} -> assert is_atom(status)
          {:error, %Error{kind: :unknown_event}} -> assert name == "nope"
        end
      end
    end

    test "random bytes and damaged fixtures as the raw body" do
      fixtures =
        Enum.map(
          ~w(payment_capture payment_failure refund_succeeded refund_failed
            account_verification account_suspended split_payment),
          &fixture/1
        )

      for _ <- 1..3000 do
        assert result_ok?(Webhook.parse(:rand.bytes(:rand.uniform(200))))

        fixture = Enum.random(fixtures)
        at = :rand.uniform(byte_size(fixture)) - 1
        <<head::binary-size(^at), _::binary-size(1), tail::binary>> = fixture

        for damaged <- [
              head,
              head <> tail,
              head <> :rand.bytes(2) <> tail,
              head <> "\"\":{[" <> tail
            ] do
          assert result_ok?(Webhook.parse(damaged))
          assert result_ok?(Webhook.construct_event(damaged, headers(), callback_token: @token))
        end
      end
    end
  end
end
