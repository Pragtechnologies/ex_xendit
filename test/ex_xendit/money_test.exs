defmodule ExXendit.MoneyTest do
  use ExUnit.Case, async: true

  alias ExXendit.Money

  doctest ExXendit.Money
  doctest ExXendit.Error

  test "minor units survive the trip to major units and back" do
    for currency <- ["PHP", "IDR", "USD", "VND"],
        minor <- [0, 1, 5, 99, 100, 101, 125_050, 9_999_999_999] do
      encoded = minor |> Money.to_major(currency) |> Jason.encode!()
      assert encoded |> Jason.decode!() |> Money.to_minor(currency) == minor
      refute encoded =~ "e"
    end
  end

  test "centavos are padded" do
    assert Jason.encode!(Money.to_major(5, "PHP")) == "0.05"
    assert Jason.encode!(Money.to_major(1050, "PHP")) == "10.50"
  end

  test "what cannot be an amount is nil, never a crash" do
    for amount <- [nil, "12", [], %{}, 1.0e300, -1.0e300, :a] do
      assert Money.to_minor(amount, "PHP") == nil
    end

    assert Money.to_minor(10, nil) == nil
    assert Money.to_minor(10.5, 1) == nil
  end
end
