defmodule ExXendit.CassetteSecretsTest do
  use ExUnit.Case, async: true

  # A cassette must never hold a key. ExVCR replaces the Authorization header
  # with "***" (see test/test_helper.exs); this test fails if one slips through.
  @files Path.wildcard("test/{cassettes,fixtures}/**/*.*")

  test "there are cassettes to check" do
    assert length(Path.wildcard("test/cassettes/**/*.json")) >= 30
  end

  test "no file under test/cassettes or test/fixtures holds a key or a Basic credential" do
    for file <- @files do
      content = File.read!(file)

      refute content =~ ~r/xnd_/i, "#{file} holds a Xendit key"
      refute content =~ ~r/Basic (?!\*\*\*")/, "#{file} holds a Basic credential"

      refute content =~ ~r/"(authorization|x-callback-token)":\s*"(?!\*\*\*")/i,
             "#{file} holds an unfiltered secret header"
    end
  end

  test "the check itself catches a credential" do
    leaked = ~s("authorization": "Basic ) <> Base.encode64("key:") <> ~s(")
    assert leaked =~ ~r/Basic (?!\*\*\*")/
    assert leaked =~ ~r/"(authorization|x-callback-token)":\s*"(?!\*\*\*")/i
    refute ~s("authorization": "***") =~ ~r/"(authorization|x-callback-token)":\s*"(?!\*\*\*")/i
  end
end
