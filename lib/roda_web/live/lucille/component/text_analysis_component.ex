defmodule RodaWeb.Lucille.Component.TextAnalysisComponent do
  @moduledoc """
  LiveComponent to display the raw markdown content of a rapport.
  """
  use RodaWeb, :live_component

  alias Roda.Repo
  alias Roda.Graph.Node

  @impl true
  def update(_, socket) do
    {:ok, socket}
  end

  @impl true
  def render(assigns) do
  end
end
