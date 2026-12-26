defmodule ExXendit.Account do
  @moduledoc """
  xenPlatform sub-accounts through Xendit's Accounts API, and the struct this
  library returns for a sub-account.

  Docs: https://docs.xendit.co/apidocs/create-account-v3 and
  https://docs.xendit.co/docs/xenplatform-v3-api-migration-guide

  From 1 February 2027 Xendit supports only sub-accounts created with
  `POST /v3/accounts` (`create/3`). They replace the `OWNED` and `MANAGED`
  accounts of the legacy `POST /v2/accounts`, which this library no longer
  calls. Xendit documents
  reading, listing and updating only on the `/v2/accounts` paths; `get/2`,
  `list/1` and `update/4` use those.

  The secret key needs the "Account Write" permission (and "Accounts Read"
  for `list/1`).

  ## Fields

    * `:id` - the sub-account id (the "business id"). Give it as
      `for_user_id:` to act for the sub-account, and as
      `destination_account_id` in a split rule
    * `:name` - the display name (`public_profile.business_name` on v2 answers)
    * `:email`
    * `:status` - see `t:status/0`
    * `:kyc_status` - on webhook events and from `get_verification/2`:
      `:pending_verification`, `:verification_in_progress`, `:passed`,
      `:awaiting_resubmission`, `:failed`; otherwise `nil`
    * `:country` - `identity.country_of_incorporation` (or `country` on v2)
    * `:entity_type` - for example `"CORPORATION"`
    * `:type` - `"MANAGED"` or `"OWNED"` on accounts of the legacy API, `nil`
      on v3 accounts
    * `:created`, `:updated` - as sent by Xendit
    * `:raw` - the decoded body this struct was built from
  """

  alias ExXendit.Client
  alias ExXendit.Error
  alias ExXendit.Params

  @typedoc """
  The status of a sub-account. Take live payments only for `:live` accounts.
  A status this library does not know is `:unknown` (read `raw["status"]`).
  """
  @type status ::
          :invited
          | :registered
          | :awaiting_docs
          | :pending_verification
          | :awaiting_resubmission
          | :live
          | :declined
          | :dormant
          | :suspected
          | :suspended
          | :cleared
          | :closed
          | :unknown

  @type kyc_status ::
          :pending_verification
          | :verification_in_progress
          | :passed
          | :awaiting_resubmission
          | :failed

  @type t :: %__MODULE__{
          id: String.t() | nil,
          name: String.t() | nil,
          email: String.t() | nil,
          status: status(),
          kyc_status: kyc_status() | :unknown | nil,
          country: String.t() | nil,
          entity_type: String.t() | nil,
          type: String.t() | nil,
          created: String.t() | nil,
          updated: String.t() | nil,
          raw: map()
        }

  defstruct [
    :id,
    :name,
    :email,
    :kyc_status,
    :country,
    :entity_type,
    :type,
    :created,
    :updated,
    status: :unknown,
    raw: %{}
  ]

  @statuses %{
    "INVITED" => :invited,
    "REGISTERED" => :registered,
    "AWAITING_DOCS" => :awaiting_docs,
    "PENDING_VERIFICATION" => :pending_verification,
    "AWAITING_RESUBMISSION" => :awaiting_resubmission,
    "LIVE" => :live,
    "DECLINED" => :declined,
    "DORMANT" => :dormant,
    "SUSPECTED" => :suspected,
    "SUSPENDED" => :suspended,
    "CLEARED" => :cleared,
    "CLOSED" => :closed
  }

  @kyc_statuses %{
    "PENDING_VERIFICATION" => :pending_verification,
    "VERIFICATION_IN_PROGRESS" => :verification_in_progress,
    "PASSED" => :passed,
    "AWAITING_RESUBMISSION" => :awaiting_resubmission,
    "FAILED" => :failed
  }

  @doc """
  Creates a sub-account (`POST /v3/accounts`).

  A sub-account cannot be deleted, in test mode either.

  The platform account has to be enabled for this API by Xendit. Otherwise the
  answer is HTTP 403 `DISALLOWED_OPERATION`, "Your account is not allowed to
  use this version. Please use v2/accounts API instead."

  ## Params

  A map with atom or string keys, sent to Xendit as it is.

    * `:name`* - the display name
    * `:email`* - the owner's email
    * `:identity`* - `%{country_of_incorporation: "PH", entity_type: "CORPORATION"}`.
      Entity types for PH: `CORPORATION`, `SOLE_PROPRIETORSHIP`, `PARTNERSHIP`,
      `INDIVIDUAL`, `ONE_PERSON_CORPORATION`
    * `:configuration` - `%{users: %{send_email_invite: true}, webhooks: %{recipient: "MASTER_ACCOUNT"}}`

  In live mode the account starts as `:registered` and its owner verifies it
  in the Xendit Dashboard; wait for the `account.verification` webhook with
  `kyc_status: :passed`. In test mode only `CORPORATION` in the country of the
  platform is accepted, without invite, and the account is `:live` at once.

  ## Examples

      ExXendit.Account.create(
        %{
          name: "Example Clinic",
          email: "owner@example.com",
          identity: %{country_of_incorporation: "PH", entity_type: "CORPORATION"}
        },
        "clinic-1001-account"
      )
      #=> {:ok, %ExXendit.Account{id: "5cafeb170a2b18519b1b8761", status: :registered, ...}}
  """
  @spec create(map(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def create(params, idempotency_key, opts \\ []) do
    with {:ok, body} <- Params.body(params, "amount"),
         {:ok, body} <- Client.post("/v3/accounts", body, idempotency_key, opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Reads a sub-account (`GET /v2/accounts/:id`).

  ## Examples

      ExXendit.Account.get("5cafeb170a2b18519b1b8761")
      #=> {:ok, %ExXendit.Account{id: "5cafeb170a2b18519b1b8761", status: :live, ...}}
  """
  @spec get(String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def get(account_id, opts \\ []) do
    with {:ok, id} <- Params.id(account_id),
         {:ok, body} <- Client.get("/v2/accounts/#{id}", opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Lists sub-accounts, newest pages by cursor (`GET /v2/accounts`).

  Filters go into the `:params` option: `:limit` (1 to 50, default 10),
  `:after_id`, `:before_id`, `:status`, `:type`, `:email`,
  `"created[gte]"` and so on.

  Returns `{:ok, %{accounts: [%ExXendit.Account{}], has_more: boolean}}`. For
  the next page give the id of the last account as `:after_id`.

  ## Examples

      ExXendit.Account.list(params: [limit: 50, status: "LIVE"])
      #=> {:ok, %{accounts: [%ExXendit.Account{}, ...], has_more: false}}
  """
  @spec list(Client.opts()) ::
          {:ok, %{accounts: [t()], has_more: boolean()}} | {:error, Error.t()}
  def list(opts \\ []) do
    with {:ok, body} <- Client.get("/v2/accounts", opts) do
      accounts = for %{} = account <- List.wrap(body["data"]), do: from_map(account)
      {:ok, %{accounts: accounts, has_more: body["has_more"] == true}}
    end
  end

  @doc """
  Updates a sub-account (`PATCH /v2/accounts/:id`). Xendit documents `:email`,
  `:public_profile` (`%{business_name: "..."}`) and `:description`.

  ## Examples

      ExXendit.Account.update("5cafeb170a2b18519b1b8761", %{email: "new-owner@example.com"}, "clinic-1001-email-2")
      #=> {:ok, %ExXendit.Account{email: "new-owner@example.com", ...}}
  """
  @spec update(String.t(), map(), String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def update(account_id, params, idempotency_key, opts \\ []) do
    with {:ok, id} <- Params.id(account_id),
         {:ok, body} <- Params.body(params, "amount"),
         {:ok, body} <- Client.patch("/v2/accounts/#{id}", body, idempotency_key, opts) do
      {:ok, from_map(body)}
    end
  end

  @doc """
  Reads the verification (KYC) of a sub-account
  (`GET /account_verification` with `for-user-id`). Use it when an
  `account.verification` webhook may have been missed: Xendit does not send
  that webhook again.

  Returns an account with `:id` and `:kyc_status` only; the details are in
  `:raw`. Xendit answers 404 when the sub-account has no verification request.

  ## Examples

      ExXendit.Account.get_verification("5cafeb170a2b18519b1b8761")
      #=> {:ok, %ExXendit.Account{id: "5cafeb170a2b18519b1b8761", kyc_status: :passed, ...}}
  """
  @spec get_verification(String.t(), Client.opts()) :: {:ok, t()} | {:error, Error.t()}
  def get_verification(account_id, opts \\ []) do
    with {:ok, id} <- Params.id(account_id),
         {:ok, body} <-
           Client.get("/account_verification", Keyword.put(opts, :for_user_id, id)) do
      {:ok, %__MODULE__{id: id, kyc_status: kyc_status(body), raw: body}}
    end
  end

  @doc """
  Builds the struct from a decoded Xendit account (v3 or v2 shape, or the
  `data` of an account webhook). It accepts any map and never raises.

  ## Examples

      iex> account = ExXendit.Account.from_map(%{
      ...>   "id" => "5cafeb170a2b18519b1b8761",
      ...>   "name" => "Example Clinic",
      ...>   "status" => "LIVE",
      ...>   "identity" => %{"country_of_incorporation" => "PH", "entity_type" => "CORPORATION"}
      ...> })
      iex> {account.id, account.name, account.status, account.country, account.entity_type}
      {"5cafeb170a2b18519b1b8761", "Example Clinic", :live, "PH", "CORPORATION"}

      iex> ExXendit.Account.from_map(%{"id" => "a-1", "kyc" => %{"status" => "PASSED"}}).kyc_status
      :passed
  """
  @spec from_map(map()) :: t()
  def from_map(%{} = map) do
    identity = submap(map["identity"])
    profile = submap(map["public_profile"])

    %__MODULE__{
      id: Params.string(map["id"]),
      name: Params.string(map["name"]) || Params.string(profile["business_name"]),
      email: Params.string(map["email"]),
      status: Map.get(@statuses, map["status"], :unknown),
      kyc_status: kyc_status(map["kyc"]),
      country:
        Params.string(identity["country_of_incorporation"]) || Params.string(map["country"]),
      entity_type: Params.string(identity["entity_type"]),
      type: Params.string(map["type"]),
      created: Params.string(map["created_at"]) || Params.string(map["created"]),
      updated: Params.string(map["updated_at"]) || Params.string(map["updated"]),
      raw: map
    }
  end

  defp submap(%{} = map), do: map
  defp submap(_other), do: %{}

  defp kyc_status(%{"status" => status}), do: Map.get(@kyc_statuses, status, :unknown)
  defp kyc_status(_kyc), do: nil
end
