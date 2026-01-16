defmodule Roda.LLM.Adapters.Voyage do
  alias Roda.LLM.Provider

  def default_config() do
    %{
      api_base_url: "https://api.voyageai.com",
      id: "voyage",
      module: __MODULE__
    }
  end

  def headers(%Provider{} = p) do
    [
      {"authorization", "Bearer #{p.api_key}"}
    ]
  end

  def embeddings(%Provider{} = p) do
    "#{p.api_base_url}/v1/embeddings"
  end

  def embeddings_contextualized(%Provider{} = p) do
    "#{p.api_base_url}/v1/contextualizedembeddings"
  end

  def parse_response_for_mode(:model, %{"data" => data}) do
    {:ok, data}
  end
end
