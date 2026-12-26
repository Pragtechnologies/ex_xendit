defmodule ExXendit.EWalletV3Test do
  @moduledoc """
  GCash and Maya through the Payments API v3, replayed from cassettes recorded
  against Xendit test mode (`test/cassettes/v3/`).

  To record again: delete the cassettes of one channel and run
  `XENDIT_RECORD=1 mix test test/ex_xendit/e_wallet_v3_test.exs` with a
  test-mode key in `config/config.secret.exs`.
  """
  use ExUnit.Case, async: false
  use ExVCR.Mock, adapter: ExVCR.Adapter.Finch

  alias ExXendit.Error
  alias ExXendit.Payment
  alias ExXendit.PaymentRequest
  alias ExXendit.Refund
  alias ExXendit.Test.Cassette

  setup do
    ExVCR.Config.cassette_library_dir("test/cassettes/v3")
    # Stay far below Xendit's rate limits while recording.
    if Cassette.recording?(), do: Process.sleep(5_000)
    :ok
  end

  defp params(channel, reference_id) do
    %{
      reference_id: reference_id,
      type: "PAY",
      country: "PH",
      currency: "PHP",
      amount: 125_050,
      channel_code: channel,
      channel_properties: %{
        success_return_url: "https://example.com/wp031/success",
        failure_return_url: "https://example.com/wp031/failure",
        cancel_return_url: "https://example.com/wp031/cancel"
      },
      description: "WP-031 test payment",
      metadata: %{"purpose" => "wp031-cassette"}
    }
  end

  # Xendit settles a simulated payment a moment later.
  defp settle, do: if(Cassette.recording?(), do: Process.sleep(10_000))

  for {name, channel} <- [{"gcash", "GCASH"}, {"maya", "PAYMAYA"}] do
    test "#{name}: create, read, pay, refund" do
      name = unquote(name)
      channel = unquote(channel)

      created =
        use_cassette "#{name}_create" do
          assert {:ok, %Payment{} = created} =
                   PaymentRequest.create(params(channel, "wp031-#{name}-1"), "wp031-#{name}-1")

          created
        end

      assert created.object == :payment_request
      assert "pr-" <> _ = created.id
      assert created.status == :requires_action
      assert created.amount == 125_050
      assert created.currency == "PHP"
      assert created.channel_code == channel
      assert created.reference_id == "wp031-#{name}-1"
      assert "https://" <> _ = Payment.redirect_url(created)

      use_cassette "#{name}_get" do
        assert {:ok, %Payment{status: :requires_action, amount: 125_050} = read} =
                 PaymentRequest.get(created.id)

        assert read.id == created.id
      end

      # Xendit's simulate endpoint covers virtual accounts, over-the-counter
      # and QR only. An e-wallet is paid in test mode on the page behind the
      # redirect URL ("Proceed to Pay"), which was done by hand for this
      # recording.
      use_cassette "#{name}_simulate_not_supported" do
        assert {:error,
                %Error{kind: :validation, code: "PAYMENT_METHOD_NOT_SUPPORTED", status: 400}} =
                 PaymentRequest.simulate(
                   created.id,
                   %{amount: 125_050, currency: "PHP"},
                   "wp031-#{name}-1-simulate"
                 )
      end

      paid =
        use_cassette "#{name}_get_paid" do
          assert {:ok, %Payment{status: :succeeded} = paid} = PaymentRequest.get(created.id)
          paid
        end

      assert "py-" <> _ = paid.payment_id

      use_cassette "#{name}_payment_get" do
        assert {:ok, %Payment{object: :payment, status: :succeeded} = payment} =
                 Payment.get(paid.payment_id)

        assert payment.id == paid.payment_id
        assert payment.payment_request_id == created.id
        assert payment.amount == 125_050
        assert payment.captured_amount == 125_050
      end

      partial = %{
        payment_id: paid.payment_id,
        reference_id: "wp031-#{name}-1-refund",
        reason: "REQUESTED_BY_CUSTOMER",
        amount: 50_025,
        currency: "PHP"
      }

      # GCash takes a partial refund at once. Maya refuses a partial refund on
      # the day of the payment, so it gets a full refund here.
      {refund, refunded} =
        if name == "gcash" do
          use_cassette "gcash_refund_create" do
            assert {:ok, %Refund{} = refund} = Refund.create(partial, "wp031-gcash-1-refund")
            {refund, 50_025}
          end
        else
          use_cassette "maya_partial_refund_same_day" do
            assert {:error, %Error{kind: :forbidden, code: "INELIGIBLE_TRANSACTION", status: 403}} =
                     Refund.create(partial, "wp031-maya-1-refund")
          end

          use_cassette "maya_refund_create" do
            full = %{
              payment_id: paid.payment_id,
              reference_id: "wp031-maya-1-refund-full",
              reason: "REQUESTED_BY_CUSTOMER"
            }

            assert {:ok, %Refund{} = refund} = Refund.create(full, "wp031-maya-1-refund-full")
            {refund, 125_050}
          end
        end

      assert "rfd-" <> _ = refund.id
      assert refund.payment_id == paid.payment_id
      assert refund.amount == refunded
      assert refund.currency == "PHP"
      assert refund.status in [:pending, :succeeded]

      settle()

      use_cassette "#{name}_refund_get" do
        assert {:ok, %Refund{amount: ^refunded} = read} = Refund.get(refund.id)
        assert read.id == refund.id
        assert read.status in [:pending, :succeeded]
      end
    end
  end

  test "a payment request that was not paid can be canceled" do
    created =
      use_cassette "gcash_cancel_create" do
        assert {:ok, created} =
                 PaymentRequest.create(params("GCASH", "wp031-gcash-2"), "wp031-gcash-2")

        created
      end

    use_cassette "gcash_cancel" do
      assert {:ok, %Payment{status: :canceled} = canceled} =
               PaymentRequest.cancel(created.id, "wp031-gcash-2-cancel")

      assert canceled.id == created.id
    end
  end

  test "an id Xendit does not know is a not_found error" do
    use_cassette "payment_request_not_found" do
      assert {:error, %Error{kind: :not_found, code: "DATA_NOT_FOUND", status: 404}} =
               PaymentRequest.get("pr-00000000-0000-4000-8000-000000000000")
    end
  end

  # Recorded 26 Dec 2026: Xendit does not deduplicate payment requests on the
  # idempotency-key header (nor on reference_id). The same call made again
  # created a second payment request. If this test fails after a new
  # recording, Xendit has changed that and the docs of ExXendit.Client need
  # an update.
  test "Xendit does not deduplicate a repeated create" do
    first =
      use_cassette "gcash_create" do
        {:ok, first} = PaymentRequest.create(params("GCASH", "wp031-gcash-1"), "wp031-gcash-1")
        first
      end

    use_cassette "gcash_create_replay" do
      assert {:ok, %Payment{status: :requires_action} = second} =
               PaymentRequest.create(params("GCASH", "wp031-gcash-1"), "wp031-gcash-1")

      assert second.reference_id == first.reference_id
      refute second.id == first.id
    end
  end
end
