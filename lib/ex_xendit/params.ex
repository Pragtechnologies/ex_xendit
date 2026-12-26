defmodule ExXendit.Params do
  @moduledoc false

  alias ExXendit.Error
  alias ExXendit.Money

  # Turns the caller's map (atom or string keys) into a request body: the
  # integer `amount` in minor units becomes `target` in major units.
  @spec body(term(), String.t(), keyword()) :: {:ok, map()} | {:error, Error.t()}
  def body(params, target, opts \\ [])

  def body(%{} = params, target, opts) when not is_struct(params) do
    params = Map.new(params, fn {key, value} -> {to_string(key), value} end)
    {amount, params} = Map.pop(params, "amount")
    currency = Map.get(params, "currency")
    params = if opts[:drop_currency], do: Map.delete(params, "currency"), else: params

    cond do
      is_nil(amount) and !opts[:amount_required] ->
        {:ok, params}

      is_integer(amount) and amount >= 0 and is_binary(currency) ->
        {:ok, Map.put(params, target, Money.to_major(amount, currency))}

      true ->
        {:error,
         Error.new(
           :validation,
           "INVALID_AMOUNT",
           "amount must be a non-negative integer in minor units, with a currency"
         )}
    end
  end

  def body(_params, _target, _opts),
    do: {:error, Error.new(:validation, "INVALID_PARAMS", "params must be a map")}

  @spec id(term()) :: {:ok, String.t()} | {:error, Error.t()}
  def id(id) when is_binary(id) do
    if id =~ ~r/\A[A-Za-z0-9_-]{1,64}\z/,
      do: {:ok, id},
      else: {:error, Error.new(:validation, "INVALID_ID", "not a Xendit id")}
  end

  def id(_id), do: {:error, Error.new(:validation, "INVALID_ID", "not a Xendit id")}

  @spec string(term()) :: String.t() | nil
  def string(value) when is_binary(value), do: value
  def string(_value), do: nil
end
