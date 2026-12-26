defmodule ExXendit.Money do
  @moduledoc """
  Converts between the integer minor units this library uses and the major
  units the Payments API v3 puts on the wire.

  Xendit's Payments API v3 sends and expects amounts as JSON numbers in major
  units (`1250.5` for PHP 1,250.50). The v3 modules of this library take and
  return integers in minor units (`125_050` centavos) so that no float is ever
  kept as money.

  Currencies without minor units (`IDR`, `VND`, `JPY`, `KRW`) use exponent 0;
  every other currency uses exponent 2.
  """

  @zero_decimal ~w(IDR VND JPY KRW)

  @doc """
  The number of decimal places of a currency.

  ## Examples

      iex> ExXendit.Money.exponent("PHP")
      2
      iex> ExXendit.Money.exponent("IDR")
      0
  """
  @spec exponent(String.t()) :: 0 | 2
  def exponent(currency) when currency in @zero_decimal, do: 0
  def exponent(currency) when is_binary(currency), do: 2

  @doc """
  Turns an amount in major units, as decoded from a Xendit response, into
  integer minor units. Returns `nil` when the amount or the currency cannot be
  read.

  ## Examples

      iex> ExXendit.Money.to_minor(1250, "PHP")
      125000
      iex> ExXendit.Money.to_minor(1250.5, "PHP")
      125050
      iex> ExXendit.Money.to_minor(10000, "IDR")
      10000
      iex> ExXendit.Money.to_minor("1250", "PHP")
      nil
  """
  @spec to_minor(term(), term()) :: integer() | nil
  def to_minor(amount, currency) when is_integer(amount) and is_binary(currency),
    do: amount * factor(currency)

  def to_minor(amount, currency)
      when is_float(amount) and is_binary(currency) and amount > -1.0e15 and amount < 1.0e15,
      do: round(amount * factor(currency))

  def to_minor(_amount, _currency), do: nil

  @doc """
  Turns integer minor units into the JSON number Xendit expects: an integer
  when the amount has no fraction, otherwise an exact decimal literal.

  ## Examples

      iex> ExXendit.Money.to_major(125000, "PHP")
      1250
      iex> ExXendit.Money.to_major(125050, "PHP") |> Jason.encode!()
      "1250.50"
      iex> ExXendit.Money.to_major(10000, "IDR")
      10000
      iex> ExXendit.Money.to_major(-50, "PHP") |> Jason.encode!()
      "-0.50"
  """
  @spec to_major(integer(), String.t()) :: integer() | struct()
  def to_major(minor, currency) when is_integer(minor) and is_binary(currency) do
    factor = factor(currency)

    case rem(minor, factor) do
      0 ->
        div(minor, factor)

      fraction ->
        sign = if minor < 0, do: "-", else: ""

        digits =
          abs(fraction) |> Integer.to_string() |> String.pad_leading(exponent(currency), "0")

        Jason.Fragment.new("#{sign}#{div(abs(minor), factor)}.#{digits}")
    end
  end

  defp factor(currency), do: Integer.pow(10, exponent(currency))
end
