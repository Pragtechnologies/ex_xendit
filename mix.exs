defmodule ExXendit.MixProject do
  use Mix.Project

  @version "2.0.0"
  @name "ExXendit"
  @organization "pragtechnologies"
  @description "Elixir library for Xendit based on https://developers.xendit.co/api-reference"
  @git "https://github.com/Pragtechnologies/ex_xendit"

  @deps [
    {:finch, "~> 0.19"},
    {:req, "~> 0.5"},
    {:jason, "~> 1.4"},
    {:exvcr, "~> 0.17", only: :test},
    {:ex_doc, "~> 0.40", only: :dev, runtime: false},
    {:excoveralls, "~> 0.18", only: :test},
    {:credo, "~> 1.7", only: [:dev], runtime: false},
    {:dialyxir, "~> 1.4", only: [:dev], runtime: false}
  ]

  def project do
    [
      app: :ex_xendit,
      version: @version,
      elixir: "~> 1.15",
      start_permanent: Mix.env() == :prod,
      deps: @deps,
      # Docs
      name: @name,
      source_url: @git,
      homepage_url: "https://www.pragtechnologies.com/",
      description: @description,
      package: package(),
      aliases: aliases(),
      docs: [
        # The main page in the docs
        main: @name,
        logo: "logo.svg",
        extras: ["README.md", "CHANGELOG.md"]
      ],
      test_coverage: [tool: ExCoveralls],
      dialyzer: [
        plt_file: {:no_warn, "priv/plts/dialyzer.plt"}
      ]
    ]
  end

  def cli do
    [
      preferred_envs: [
        coveralls: :test,
        "coveralls.detail": :test,
        "coveralls.post": :test,
        "coveralls.html": :test
      ]
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger]
    ]
  end

  defp aliases do
    [
      # coveralls is a test-only dependency, dialyzer and credo are dev-only.
      check: ["cmd env MIX_ENV=test mix coveralls", "dialyzer", "credo"]
    ]
  end

  defp package do
    [
      licenses: ["Apache-2.0"],
      links: %{"GitHub" => @git},
      maintainers: [@organization]
    ]
  end
end
