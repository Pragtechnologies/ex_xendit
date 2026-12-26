defmodule ExXendit.Test.Cassette do
  @moduledoc """
  Sends every test request through ExVCR and keeps the suite off the network.

  Req 0.5 and later call `Finch.stream_while/5`, which ExVCR's Finch adapter
  does not mock, so without this module a test inside `use_cassette` silently
  calls the real Xendit API. This Req adapter calls `Finch.request/3`, which
  ExVCR does mock.

  Three things stop a real call in a normal run: the secret key is a
  placeholder, ExVCR is in strict mode, and the connection pool does not exist.

  To record, run one file with `XENDIT_RECORD=1`. Only the paths of the new
  modules (payments, refunds, accounts, split rules) can then be reached, and only with a test-mode key.
  """

  @pool ExXendit.Test.RecordingPool

  def recording?, do: System.get_env("XENDIT_RECORD") == "1"

  def setup do
    Req.default_options(adapter: __MODULE__)

    # ExVCR keeps its settings per process unless this is set, and the filters
    # below would then not reach the test processes: a recording would write
    # the Authorization header into the cassette.
    Application.put_env(:exvcr, :enable_global_settings, true)

    ExVCR.Config.filter_request_headers("authorization")
    ExVCR.Config.filter_request_headers("Authorization")
    ExVCR.Config.filter_request_headers("x-callback-token")
    ExVCR.Config.filter_sensitive_data("xnd_[A-Za-z0-9_]+", "XENDIT_KEY")
    ExVCR.Config.filter_sensitive_data("Basic [A-Za-z0-9+/=]+", "***")
    ExVCR.Config.response_headers_blacklist(["set-cookie", "Set-Cookie"])

    if recording?() do
      if not String.starts_with?(
           Application.fetch_env!(:ex_xendit, :secret_key),
           "xnd_development_"
         ),
         do: raise("recording needs a test-mode key")

      {:ok, _} = Finch.start_link(name: @pool)
      ExUnit.after_suite(fn _result -> scrub() end)
    else
      Application.put_env(:ex_xendit, :secret_key, "placeholder")
      ExVCR.Config.strict_mode(true)
    end
  end

  # Second line of defense after a recording: no cassette keeps a credential,
  # whatever the filters did.
  def scrub do
    for file <- Path.wildcard("test/cassettes/**/*.json") do
      content = File.read!(file)

      scrubbed =
        content
        |> String.replace(~r/"(authorization|x-callback-token)":\s*"[^"]*"/i, ~s("\\1": "***"))
        |> String.replace(~r/xnd_[A-Za-z0-9_]+/, "XENDIT_KEY")

      if scrubbed != content, do: File.write!(file, scrubbed)
    end
  end

  def run(%Req.Request{} = request) do
    headers = for {name, values} <- request.headers, value <- values, do: {name, value}
    finch_request = Finch.build(request.method, request.url, headers, request.body)

    case Finch.request(finch_request, pool(request.url), []) do
      {:ok, response} ->
        {request,
         Req.Response.new(
           status: response.status,
           headers: List.keydelete(response.headers, "content-encoding", 0),
           body: unzip(response.body)
         )}

      {:error, exception} ->
        {request, exception}
    end
  end

  defp unzip(<<31, 139, _::binary>> = body), do: :zlib.gunzip(body)
  defp unzip(body), do: body

  defp pool(url) do
    if recording?() and url.host == "api.xendit.co" and
         url.path =~
           ~r{\A/(v3/(payment_requests|payments|refunds|accounts|payment_tokens|payouts)|balance|v2/accounts|split_rules|sessions|recurring/plans|customers)(/|\z)},
       do: @pool,
       else: ExXendit.Test.NoNetwork
  end
end

defmodule ExXendit.Test.Stub do
  @moduledoc """
  Options that answer a v3 call with a canned response, without ExVCR. The
  request is sent to the test process as `{:request, %Req.Request{}}`.
  Give a list of `{status, body}` to answer several attempts in order.
  """

  def opts(status, body, extra \\ []), do: sequence([{status, body}], extra)

  def sequence(responses, extra \\ []) do
    Process.put(__MODULE__, responses)

    Keyword.merge(
      [secret_key: "stub-key", retry_delay: 0, req_options: [adapter: __MODULE__]],
      extra
    )
  end

  def run(request) do
    send(self(), {:request, request})
    [next | rest] = Process.get(__MODULE__)
    Process.put(__MODULE__, rest ++ [next])

    case next do
      {status, body} -> {request, Req.Response.new(status: status, body: body)}
      %{__exception__: true} = exception -> {request, exception}
    end
  end
end

ExXendit.Test.Cassette.setup()
ExUnit.start()
