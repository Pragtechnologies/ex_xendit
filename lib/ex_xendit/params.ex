defmodule ExXendit.Params do
  @moduledoc false

  alias ExXendit.Error
  alias ExXendit.Money

  # Turns the caller's map (atom or string keys) into a request body: the
  # integer `amount` in minor units becomes `target` in major units.
  @spec body(term(), String.t(), keyword()) :: {:ok, map()} | {:error, Error.t()}
  def body(params, target, opts \\ [])

  def body(%{} = params, target, opts) when not is_struct(params) do
    if card_data?(params), do: card_data_error(), else: convert(params, target, opts)
  end

  def body(_params, _target, _opts),
    do: {:error, Error.new(:validation, "INVALID_PARAMS", "params must be a map")}

  # Card numbers never pass through this library: they go from the browser to
  # Xendit (Components or the hosted page). Anything else puts the caller in
  # PCI DSS scope.
  @card_keys ~w(card_number cvn cvv card_details)

  defp card_data?(%{} = map) when not is_struct(map) do
    Enum.any?(map, fn {key, value} -> to_string(key) in @card_keys or card_data?(value) end)
  end

  defp card_data?(list) when is_list(list), do: Enum.any?(list, &card_data?/1)
  defp card_data?(_other), do: false

  defp card_data_error do
    {:error,
     Error.new(
       :validation,
       "CARD_DATA_NOT_ALLOWED",
       "card numbers must not be sent through this library; use a Session"
     )}
  end

  defp convert(params, target, opts) do
    params = Map.new(params, fn {key, value} -> {to_string(key), value} end)
    {amount, params} = Map.pop(params, "amount")
    currency = Map.get(params, "currency")
    params = if opts[:drop_currency], do: Map.delete(params, "currency"), else: params

    cond do
      is_nil(amount) and !opts[:amount_required] ->
        items(params, currency)

      is_integer(amount) and amount >= 0 and is_binary(currency) ->
        params |> Map.put(target, Money.to_major(amount, currency)) |> items(currency)

      true ->
        {:error,
         Error.new(
           :validation,
           "INVALID_AMOUNT",
           "amount must be a non-negative integer in minor units, with a currency"
         )}
    end
  end

  # `items[].net_unit_amount` is money too: integer minor units in, major out.
  defp items(%{"items" => [_ | _] = items} = params, currency) when is_binary(currency) do
    converted =
      Enum.map(items, fn
        %{} = item when not is_struct(item) ->
          item = Map.new(item, fn {key, value} -> {to_string(key), value} end)

          case item["net_unit_amount"] do
            amount when is_integer(amount) ->
              Map.put(item, "net_unit_amount", Money.to_major(amount, currency))

            _other ->
              :error
          end

        _other ->
          :error
      end)

    if :error in converted do
      {:error,
       Error.new(
         :validation,
         "INVALID_ITEMS",
         "items must be maps with net_unit_amount as an integer in minor units"
       )}
    else
      {:ok, Map.put(params, "items", converted)}
    end
  end

  defp items(params, _currency), do: {:ok, params}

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
