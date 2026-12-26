defmodule ExXendit.Balance do
  @moduledoc """
  The balance of your Xendit account, to check before a payout run.

  Docs: https://docs.xendit.co/apidocs/get-balance
  """

  alias ExXendit.Client
  alias ExXendit.Error
  alias ExXendit.Money

  @doc """
  Reads the balance in one currency, as integer minor units. (Xendit answers
  in major units, `2996520.46` for PHP; the library converts.)

  Options, next to those of `ExXendit.Client`:

    * `:account_type` - `"CASH"` (default) or `"HOLDING"`
    * `:for_user_id` - the balance of a sub-account

  ## Examples

      ExXendit.Balance.get("PHP")
      #=> {:ok, 124_123_100}
  """
  @spec get(String.t(), Client.opts() | keyword()) :: {:ok, integer()} | {:error, Error.t()}
  def get(currency, opts \\ []) when is_binary(currency) do
    {account_type, opts} = Keyword.pop(opts, :account_type, "CASH")
    opts = Keyword.put(opts, :params, account_type: account_type, currency: currency)

    with {:ok, body} <- Client.get("/balance", opts) do
      case Money.to_minor(body["balance"], currency) do
        nil ->
          {:error,
           %Error{
             kind: :invalid_response,
             code: "UNEXPECTED_BODY",
             message: "no balance in the answer",
             raw: body
           }}

        minor ->
          {:ok, minor}
      end
    end
  end
end
