defmodule ExXendit.CardsLiveTest do
  @moduledoc """
  Card sessions, payment tokens and plans replayed from cassettes recorded
  against Xendit test mode on 26 Dec 2026 (`test/cassettes/cards/`).

  The test card of session `wp033-session-2` was entered by a person on
  Xendit's hosted page; everything else was called through the library. The
  cardholder's email and phone are masked in the cassettes.
  """
  use ExUnit.Case, async: false
  use ExVCR.Mock, adapter: ExVCR.Adapter.Finch

  alias ExXendit.Error
  alias ExXendit.Payment
  alias ExXendit.PaymentRequest
  alias ExXendit.PaymentToken
  alias ExXendit.Session
  alias ExXendit.Subscription
  alias ExXendit.Subscription.Cycle

  @customer "cust-bb8569b0-c609-4533-9e45-58da1e3dae20"
  @unknown_token "pt-00000000-0000-4000-8000-000000000001"
  @paid_session "ps-6b2fa2805940ce5475653e60"
  @token "pt-a6ff8f2f-0c24-8533-a300-c5bf7ed40bd1"
  @plan "repl_eeda636a-b270-4ab4-be2e-9a21461b77fb"
  @cycle "recy_8c12a01b-78d5-486c-92e4-2f4faa63bc2f"

  setup do
    ExVCR.Config.cassette_library_dir("test/cassettes/cards")
    :ok
  end

  defp session_params(reference, customer) do
    Map.merge(customer, %{
      reference_id: reference,
      session_type: "PAY",
      mode: "PAYMENT_LINK",
      currency: "PHP",
      country: "PH",
      amount: 125_050,
      allowed_payment_channels: ["CARDS"],
      allow_save_payment_method: "FORCED",
      success_return_url: "https://example.com/pay/success",
      cancel_return_url: "https://example.com/pay/cancel"
    })
  end

  test "a card session is created, read and canceled" do
    customer = %{
      description: "WP033 card session",
      customer: %{
        type: "INDIVIDUAL",
        reference_id: "wp033-patient-1",
        email: "wp033-patient@example.com",
        individual_detail: %{given_names: "Test", surname: "Patient"}
      }
    }

    session =
      use_cassette "session_create" do
        assert {:ok, %Session{} = session} =
                 Session.create(session_params("wp033-session-1", customer), "wp033-session-1")

        session
      end

    assert "ps-" <> _ = session.id
    assert byte_size(session.id) == 27
    assert session.status == :active
    assert session.reference_id == "wp033-session-1"
    assert {session.session_type, session.mode} == {"PAY", "PAYMENT_LINK"}
    assert {session.amount, session.currency, session.country} == {125_050, "PHP", "PH"}
    assert session.customer_id == @customer
    assert "https://dev.xen.to/" <> _ = session.payment_link_url
    assert session.components_sdk_key == nil
    assert session.payment_id == nil and session.payment_token_id == nil
    # Xendit documents 30 minutes; test mode gave 24 hours.
    assert session.raw["expires_ttl"] == 86_399
    assert "2026-12-27T" <> _ = session.expires_at

    use_cassette "session_get" do
      assert {:ok, %Session{status: :active} = read} = Session.get(session.id)
      assert read.id == session.id
      assert read.payment_link_url == session.payment_link_url
    end

    use_cassette "session_cancel" do
      assert {:ok, %Session{status: :canceled} = canceled} =
               Session.cancel(session.id, "wp033-session-1-cancel")

      assert canceled.id == session.id
      refute Map.has_key?(canceled.raw, "expires_ttl")
    end
  end

  test "a session for a customer that exists" do
    use_cassette "session_save_card_create" do
      assert {:ok, %Session{status: :active, customer_id: @customer, amount: 125_050}} =
               Session.create(
                 session_params("wp033-session-2", %{
                   customer_id: @customer,
                   description: "WP033 card session to pay"
                 }),
                 "wp033-session-2"
               )
    end
  end

  test "a payment token that does not exist" do
    use_cassette "payment_token_get_not_found" do
      assert {:error, %Error{kind: :not_found, code: "DATA_NOT_FOUND", status: 404}} =
               PaymentToken.get(@unknown_token)
    end
  end

  test "a plan for a payment token that does not exist is refused with 404" do
    use_cassette "plan_create_unknown_token" do
      assert {:error, %Error{kind: :not_found, code: "DATA_NOT_FOUND", status: 404} = error} =
               Subscription.create(
                 %{
                   reference_id: "wp033-plan-0",
                   customer_id: @customer,
                   currency: "PHP",
                   amount: 499_900,
                   schedule: %{
                     interval: "MONTH",
                     interval_count: 1,
                     anchor_date: "2027-02-01T00:00:00Z"
                   },
                   payment_tokens: [%{payment_token_id: @unknown_token, rank: 1}],
                   failed_cycle_action: "STOP"
                 },
                 "wp033-plan-0"
               )

      assert error.message =~ "No payment method found"
    end
  end

  test "the paid session holds the payment and the saved card" do
    use_cassette "session_completed_get" do
      assert {:ok,
              %Session{
                status: :completed,
                payment_token_id: @token,
                payment_id: "py-" <> _,
                payment_request_id: "pr-" <> _,
                amount: 125_050
              }} = Session.get(@paid_session)
    end

    use_cassette "payment_token_get" do
      assert {:ok, %PaymentToken{} = token} = PaymentToken.get(@token)
      assert token.status == :active
      assert token.channel_code == "CARDS"
      assert token.customer_id == @customer
      assert {token.country, token.currency} == {"PH", "PHP"}
      assert token.actions == []

      assert token.card == %{
               masked_number: "520000XXXXXX2151",
               network: "MASTERCARD",
               type: "CREDIT",
               issuer: "PT BANK NEGARA INDONESIA TBK",
               country: "ID",
               expiry_month: "02",
               expiry_year: "2030",
               fingerprint: "6613f5d6822a0b001709a0e1"
             }

      # Xendit names the token after the session and marks how it was made.
      assert "wp033-session-2_" <> _ = token.reference_id
      assert token.raw["channel_properties"]["card_on_file_type"] == "CUSTOMER_UNSCHEDULED"
      assert token.raw["token_details"]["authentication_data"]["flow"] == "CHALLENGE"
    end
  end

  test "the saved card is charged without the customer, and succeeds at once" do
    use_cassette "saved_card_charge" do
      assert {:ok,
              %Payment{
                status: :succeeded,
                amount: 50_025,
                currency: "PHP",
                channel_code: "CARDS",
                reference_id: "wp033-charge-1",
                payment_id: "py-" <> _,
                actions: []
              } = payment} =
               PaymentRequest.create(
                 %{
                   reference_id: "wp033-charge-1",
                   payment_token_id: @token,
                   country: "PH",
                   currency: "PHP",
                   amount: 50_025,
                   channel_properties: %{
                     card_on_file_type: "MERCHANT_UNSCHEDULED",
                     transaction_sequence: "SUBSEQUENT",
                     success_return_url: "https://example.com/pay/success",
                     failure_return_url: "https://example.com/pay/failure"
                   },
                   description: "WP033 saved card charge"
                 },
                 "wp033-charge-1"
               )

      assert payment.raw["payment_token_id"] == @token
      assert payment.raw["capture_method"] == "AUTOMATIC"
    end
  end

  test "a monthly plan on the saved card, one simulated cycle, then deactivated" do
    use_cassette "plan_create" do
      assert {:ok, %Subscription{} = plan} =
               Subscription.create(
                 %{
                   reference_id: "wp033-plan-1",
                   customer_id: @customer,
                   currency: "PHP",
                   amount: 499_900,
                   schedule: %{
                     interval: "MONTH",
                     interval_count: 1,
                     anchor_date: "2027-02-01T00:00:00Z"
                   },
                   payment_tokens: [%{payment_token_id: @token, rank: 1}],
                   failed_cycle_action: "STOP",
                   description: "WP033 monthly plan"
                 },
                 "wp033-plan-1"
               )

      assert plan.id == @plan
      # Active at once, although the docs say to wait for the webhook.
      assert plan.status == :active
      assert {plan.amount, plan.currency, plan.country} == {499_900, "PHP", "PH"}
      assert plan.payment_tokens == [%{payment_token_id: @token, rank: 1}]
      assert plan.immediate_payment == false
      assert plan.failed_cycle_action == "STOP"
      assert plan.recurring_cycle_count == 0
      assert plan.schedule["interval"] == "MONTH"
      assert plan.schedule["anchor_date"] == "2027-02-01T00:00:00Z"
    end

    use_cassette "plan_get" do
      assert {:ok, %Subscription{id: @plan, status: :active}} = Subscription.get(@plan)
    end

    use_cassette "plan_cycles" do
      assert {:ok, %{cycles: [%Cycle{} = cycle], has_more: false, next_token: nil}} =
               Subscription.list_cycles(@plan)

      assert cycle.id == @cycle
      assert cycle.plan_id == @plan
      assert {cycle.status, cycle.type, cycle.cycle_number} == {:scheduled, "SCHEDULED", 1}
      assert {cycle.amount, cycle.currency} == {499_900, "PHP"}
      assert "2027-02-01T00:00:00" <> _ = cycle.scheduled_at
    end

    use_cassette "cycle_simulate" do
      assert {:ok, %Cycle{status: :pending, attempt_count: 1, forced_attempt_count: 0} = cycle} =
               Subscription.simulate_cycle(@plan, @cycle, 499_900, "PHP", "wp033-simulate-1")

      assert [%{type: "INITIAL", status: "PENDING", payment_id: nil, payment_token_id: @token}] =
               cycle.attempts
    end

    use_cassette "cycle_get_after_simulate" do
      assert {:ok, %Cycle{status: :succeeded, attempt_count: 1} = cycle} =
               Subscription.get_cycle(@plan, @cycle)

      assert [%{status: "SUCCEEDED", payment_id: "py-" <> _, failure_code: nil}] = cycle.attempts
    end

    use_cassette "plan_deactivate" do
      assert {:ok, %Subscription{id: @plan, status: :inactive}} =
               Subscription.deactivate(@plan, "wp033-plan-1-stop")
    end
  end

  test "the saved card is removed" do
    use_cassette "payment_token_cancel" do
      assert {:ok, %PaymentToken{id: @token, status: :canceled}} =
               PaymentToken.cancel(@token, "wp033-token-cancel")
    end
  end
end
