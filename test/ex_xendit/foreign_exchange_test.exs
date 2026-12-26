defmodule ExXendit.ForeignExchangeTest do
  use ExUnit.Case, async: false
  use ExVCR.Mock, adapter: ExVCR.Adapter.Finch

  alias ExXendit.ForeignExchange

  setup do
    ExVCR.Config.cassette_library_dir("test/cassettes/foreign_exchange")
    :ok
  end

  describe "create_quote/2" do
    test "will return valid result" do
      use_cassette "valid_create_quote" do
        params = %{
          reference_id: "fx-quote-test-1",
          type: "CONVERSION",
          source_currency: "USD",
          destination_currency: "PHP",
          source_amount: 10_000
        }

        assert {:ok, %{status: 200, body: body}} = ForeignExchange.create_quote(params)
        assert body["quote_id"] == "qo-7c4d2e1f-a8b9-4f3e-9d6c-5a1b2c3d4e5f"
        assert body["fx_rate"] == 58.1234
        assert body["destination_currency"] == "PHP"
        assert body["expires"]
      end
    end
  end

  # The three cassettes below are hand-written from Xendit's documentation
  # (marked in their response headers), not recorded: they cover the request
  # path and headers of functions that had no test.
  describe "get_quote/2" do
    test "will return valid result" do
      use_cassette "valid_get_quote" do
        assert {:ok, %{status: 200, body: body}} =
                 ForeignExchange.get_quote("qo-7c4d2e1f-a8b9-4f3e-9d6c-5a1b2c3d4e5f")

        assert body["quote_id"] == "qo-7c4d2e1f-a8b9-4f3e-9d6c-5a1b2c3d4e5f"
      end
    end
  end

  describe "create_conversion/2" do
    test "will return valid result" do
      use_cassette "valid_create_conversion" do
        params = %{
          quote_id: "qo-7c4d2e1f-a8b9-4f3e-9d6c-5a1b2c3d4e5f",
          reference_id: "fx-conversion-test-1"
        }

        assert {:ok, %{status: 200, body: body}} = ForeignExchange.create_conversion(params)
        assert body["conversion_id"] == "cnv-00000000-0000-4000-8000-000000000001"
        assert body["status"] == "PENDING"
      end
    end
  end

  describe "get_conversion/2" do
    test "will return valid result" do
      use_cassette "valid_get_conversion" do
        assert {:ok, %{status: 200, body: body}} =
                 ForeignExchange.get_conversion("cnv-00000000-0000-4000-8000-000000000001")

        assert body["status"] == "SUCCEEDED"
      end
    end
  end
end
