defmodule ExXendit.XenPlatformLiveTest do
  @moduledoc """
  xenPlatform calls replayed from cassettes recorded against Xendit test mode
  on 26 Dec 2026 (`test/cassettes/xen_platform/`).

  The test account was not enabled for the Accounts API v3, so no sub-account
  could be created: the calls that need one (`Account.get/2`, `update/4`,
  `get_verification/2`, a payment with a split) are covered only by the
  stubbed tests in `account_test.exs`.
  """
  use ExUnit.Case, async: false
  use ExVCR.Mock, adapter: ExVCR.Adapter.Finch

  alias ExXendit.Account
  alias ExXendit.Error
  alias ExXendit.SplitRule

  # The business id of the test platform account, as it appears in the cassettes.
  @platform "6163f373dac5503a0705b783"

  setup do
    ExVCR.Config.cassette_library_dir("test/cassettes/xen_platform")
    :ok
  end

  defp rule(name, description) do
    %{
      name: name,
      description: description,
      routes: [
        %{
          percent_bps: 525,
          currency: "PHP",
          destination_account_id: @platform,
          reference_id: "platform-fee"
        }
      ]
    }
  end

  test "an account that is not enabled for the Accounts API v3 is told so" do
    use_cassette "account_create_not_enabled" do
      assert {:error,
              %Error{
                kind: :forbidden,
                code: "DISALLOWED_OPERATION",
                status: 403,
                message: message
              }} =
               Account.create(
                 %{
                   name: "WP-032 Test Clinic",
                   email: "wp032-clinic@example.com",
                   identity: %{country_of_incorporation: "PH", entity_type: "CORPORATION"}
                 },
                 "wp032-account-1"
               )

      assert message =~ "not allowed to use this version"
    end
  end

  test "list/1 with a filter that matches nothing" do
    use_cassette "account_list_by_email" do
      assert {:ok, %{accounts: [], has_more: false}} =
               Account.list(params: [limit: 1, email: "wp032-clinic@example.com"])
    end
  end

  test "a split rule is created and read back" do
    created =
      use_cassette "split_rule_create" do
        assert {:ok, %SplitRule{} = created} =
                 SplitRule.create(
                   rule("WP032 platform fee", "Platform fee of 525 basis points"),
                   "wp032-split-rule-2"
                 )

        created
      end

    assert "splitru_" <> _ = created.id
    assert created.name == "WP032 platform fee"
    assert created.description == "Platform fee of 525 basis points"
    assert "2026-12-26T" <> _ = created.created
    assert "2026-12-26T" <> _ = created.updated

    assert created.routes == [
             %{
               flat_amount: nil,
               percent_bps: 525,
               currency: "PHP",
               destination_account_id: @platform,
               reference_id: "platform-fee"
             }
           ]

    use_cassette "split_rule_get" do
      assert {:ok, %SplitRule{} = read} = SplitRule.get(created.id)
      assert read.id == created.id
      assert read.routes == created.routes
    end
  end

  test "Xendit accepts only letters, digits and spaces in a rule's name and description" do
    use_cassette "split_rule_create_invalid_name" do
      assert {:error,
              %Error{kind: :validation, code: "API_VALIDATION_ERROR", status: 400} = error} =
               SplitRule.create(
                 rule("WP-032 platform fee", "5.25% to the platform"),
                 "wp032-split-rule-1"
               )

      assert Enum.map(error.raw["errors"], & &1["path"]) == ["body.description", "body.name"]
    end
  end
end
