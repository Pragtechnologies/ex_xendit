defmodule ExXendit.PayoutsLiveTest do
  @moduledoc """
  Payouts v3, the balance and the refund list replayed from cassettes recorded
  against Xendit test mode on 26 Dec 2026 (`test/cassettes/payouts/`).
  Recipients are synthetic.
  """
  use ExUnit.Case, async: false
  use ExVCR.Mock, adapter: ExVCR.Adapter.Finch

  alias ExXendit.Balance
  alias ExXendit.Error
  alias ExXendit.Payout
  alias ExXendit.Refund

  @gcash "po-f3286824-05fa-4102-8912-e53dbd695d31"
  @bad "po-5b19c198-a2af-477b-90f0-b47c98a23076"
  @bank "po-5dbe7ab6-b72d-438b-9430-441c3217c08c"
  @address %{country: "PH", city: "Cebu City", street_line_1: "1 Example Street"}

  setup do
    ExVCR.Config.cassette_library_dir("test/cassettes/payouts")
    :ok
  end

  defp params(reference, recipient, amount) do
    %{
      reference_id: reference,
      payout_details: %{
        source_currency: "PHP",
        destination_currency: "PHP",
        source_amount: amount
      },
      recipient: recipient,
      source_of_fund: "BUSINESS_REVENUE",
      purpose_code: "MEDICAL",
      description: "WP034 test payout"
    }
  end

  defp person(number, address \\ @address) do
    %{
      type: "INDIVIDUAL",
      given_name: "Test",
      surname: "Doctor",
      relationship: "SUPPLIER",
      address: address,
      account_details: %{
        currency: "PHP",
        account_country: "PH",
        account_holder_name: "Test Doctor",
        account_number: number,
        routing_type_1: "WALLET",
        routing_value_1: "PH_GCASH"
      }
    }
  end

  defp business(number, routing_type, routing_value, address) do
    %{
      type: "BUSINESS",
      business_name: "WP034 Test Clinic",
      relationship: "SUPPLIER",
      address: address,
      account_details: %{
        currency: "PHP",
        account_country: "PH",
        account_holder_name: "WP034 Test Clinic",
        account_number: number,
        routing_type_1: routing_type,
        routing_value_1: routing_value
      }
    }
  end

  test "the balance comes in major units and is returned in minor units" do
    use_cassette "balance_php" do
      assert {:ok, 299_652_046} = Balance.get("PHP")
    end
  end

  test "a GCash payout to a person: accepted, replayed by its key, then final" do
    use_cassette "payout_gcash_create" do
      assert {:ok, %Payout{} = payout} =
               Payout.create(
                 params("wp034-payout-1", person("09170000001"), 10_000),
                 "wp034-payout-1"
               )

      assert payout.id == @gcash
      assert payout.status == :accepted
      assert payout.reference_id == "wp034-payout-1"
      assert payout.type == "B2C"
      assert payout.channel == "PH_GCASH"
      # Xendit answers with the destination amount only, in minor units.
      assert {payout.destination_amount, payout.destination_currency} == {10_000, "PHP"}
      assert payout.source_amount == nil
      assert "2026-12-26T12:01:" <> _ = payout.estimated_arrival_time
    end

    use_cassette "payout_gcash_get" do
      assert {:ok, %Payout{id: @gcash, status: :requested}} = Payout.get(@gcash)
    end

    # The same key and body give the first payout back, not a second one.
    use_cassette "payout_gcash_replay" do
      assert {:ok, %Payout{id: @gcash, status: :routing}} =
               Payout.create(
                 params("wp034-payout-1", person("09170000001"), 10_000),
                 "wp034-payout-1"
               )
    end

    # Final about three and a half minutes after the request.
    use_cassette "payout_gcash_get_final" do
      assert {:ok,
              %Payout{
                id: @gcash,
                status: :succeeded,
                failure_code: nil,
                destination_amount: 10_000,
                processor_reference: "SIMULATED_PARTNER_REFERENCE_" <> _
              }} = Payout.get(@gcash)
    end
  end

  test "Xendit's test account number 121212 fails as an invalid destination" do
    use_cassette "payout_invalid_destination_create" do
      assert {:ok, %Payout{id: @bad, status: :accepted, failure_code: nil}} =
               Payout.create(params("wp034-payout-2", person("121212"), 10_000), "wp034-payout-2")
    end

    use_cassette "payout_invalid_destination_get" do
      assert {:ok,
              %Payout{
                id: @bad,
                status: :failed,
                failure_code: "INVALID_DESTINATION",
                processor_reference: nil
              }} = Payout.get(@bad)
    end
  end

  test "an e-wallet payout to a business is refused" do
    use_cassette "payout_wallet_business_refused" do
      assert {:error,
              %Error{kind: :validation, code: "API_VALIDATION_ERROR", status: 400} = error} =
               Payout.create(
                 params(
                   "wp034-payout-1",
                   business("09170000001", "WALLET", "PH_GCASH", %{country: "PH"}),
                   10_000
                 ),
                 "wp034-payout-1"
               )

      assert error.raw["errors"] == ["WALLET routing is only supported for INDIVIDUAL recipients"]
    end
  end

  test "a bank is named by its SWIFT code, not by a channel code" do
    use_cassette "payout_bank_swift_code_required" do
      assert {:error, %Error{code: "API_VALIDATION_ERROR"} = error} =
               Payout.create(
                 params(
                   "wp034-payout-3",
                   business("000000001234", "SWIFT", "PH_BDO", @address),
                   25_050
                 ),
                 "wp034-payout-3"
               )

      assert error.raw["errors"] == ["SWIFT code must be either 8 or 11 characters long"]
    end

    use_cassette "payout_bank_create" do
      assert {:ok,
              %Payout{
                id: @bank,
                status: :accepted,
                type: "B2B",
                destination_amount: 25_050,
                channel: "BNORPHMM"
              }} =
               Payout.create(
                 params(
                   "wp034-payout-3",
                   business("000000001234", "SWIFT", "BNORPHMM", @address),
                   25_050
                 ),
                 "wp034-payout-3b"
               )
    end

    use_cassette "payout_bank_get" do
      assert {:ok, %Payout{id: @bank, status: :succeeded, destination_amount: 25_050}} =
               Payout.get(@bank)
    end
  end

  test "a payout is canceled right after it was accepted" do
    payout =
      use_cassette "payout_cancel_create" do
        assert {:ok, %Payout{status: :accepted} = payout} =
                 Payout.create(
                   params("wp034-payout-4", person("09170000004"), 10_000),
                   "wp034-payout-4"
                 )

        payout
      end

    use_cassette "payout_cancel" do
      assert {:ok, %Payout{status: :canceled} = canceled} =
               Payout.cancel(payout.id, "wp034-payout-4-cancel")

      assert canceled.id == payout.id
    end
  end

  test "the refunds of a payment, to find one by our own reference" do
    use_cassette "refund_list" do
      assert {:ok, [%Refund{} = refund]} =
               Refund.list("py-419bcada-f8c9-441d-bdf1-1ceb8e16baa2")

      assert refund.reference_id == "wp031-gcash-1-refund"
      assert {refund.status, refund.amount, refund.currency} == {:succeeded, 50_025, "PHP"}
    end
  end
end
