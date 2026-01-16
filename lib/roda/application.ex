defmodule Roda.Application do
  # See https://hexdocs.pm/elixir/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      RodaWeb.Telemetry,
      Roda.Vault,
      Roda.Repo,
      {DNSCluster, query: Application.get_env(:roda, :dns_cluster_query) || :ignore},
      {Oban, Application.fetch_env!(:roda, Oban)},
      {Phoenix.PubSub, name: Roda.PubSub},
      PdfExtractor,
      # PDF generation for exports
      ChromicPDF,
      # In-memory cache for quotes (Lucille6)
      {Cachex, name: :quotes_cache},
      # Temporary cache for CSV exports
      RodaWeb.ExportCache,
      # Start a worker by calling: Roda.Worker.start_link(arg)
      # {Roda.Worker, arg},
      # Start to serve requests, typically the last entry
      RodaWeb.Endpoint
    ]

    # Attach telemetry handlers for audit logging
    attach_telemetry_handlers()

    # See https://hexdocs.pm/elixir/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: Roda.Supervisor]
    Supervisor.start_link(children, opts)
  end

  defp attach_telemetry_handlers do
    :telemetry.attach_many(
      "roda-audit-logger",
      [
        [:roda, :organizations, :group, :created],
        [:roda, :organizations, :group, :deleted],
        [:roda, :organizations, :group, :creation_failed],
        [:roda, :organizations, :member, :added],
        [:roda, :organizations, :member, :removed],
        [:roda, :organizations, :member, :role_changed],
        [:roda, :security, :access_denied]
      ],
      &Roda.Telemetry.AuditHandler.handle_event/4,
      nil
    )
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    RodaWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
