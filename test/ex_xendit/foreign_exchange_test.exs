defmodule ExXendit.ForeignExchangeTest do
  use ExUnit.Case, async: true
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
end
