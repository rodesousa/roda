defmodule Roda.LLM do
  @moduledoc """
  Provides interface for interacting with LLM providers.

  Supports multiple operations: model listing, chat completion, embeddings,
  audio transcription, and streaming chat completion.
  """

  # @behaviour Roda.Llm.LlmBehaviour
  alias ElixirLS.LanguageServer.MCP.RequestHandler
  alias Roda.LLM.Provider
  require Logger

  @doc """
  Lists available models from the provider.

  ## Parameters
    - `provider`: The Provider struct with API credentials

  ## Returns
    - `{:ok, models}` - List of available models
    - `{:error, :capacity_exceeded}` - Rate limit exceeded
    - `{:error, :bad_api_key}` - Invalid API key
    - `{:error, :bad_url}` - Invalid API URL
    - `{:error, status}` - HTTP error status

  ## Example

      iex> provider = %Roda.LLM.Provider{provider_type: :openai, api_key: "key", api_base_url: "https://api.openai.com"}
      iex> Roda.LLM.models(provider)
      {:ok, [%{id: "gpt-4", ...}]}
  """
  def models(%Provider{} = provider) do
    adapter =
      get_adapter(provider)

    response =
      adapter.module.models(provider)
      |> Req.get(
        headers: adapter.module.headers(provider),
        receive_timeout: 60_000
      )

    with {:ok, %{status: 200, body: body}} <- response,
         content <- adapter.module.parse_response_for_mode(:model, body) do
      content
    else
      {:ok, %{status: 429}} ->
        {:error, :capacity_exceeded}

      {:ok, %{status: 401}} ->
        {:error, :bad_api_key}

      {:ok, %{status: status}} ->
        {:error, status}

      _ ->
        {:error, :bad_url}
    end
  end

  @doc """
  Sends a chat completion request to the LLM provider.

  ## Parameters
    - `provider`: The Provider struct with API credentials
    - `message`: List of messages in format [%{role: "user", content: "..."}]

  ## Returns
    - `{:ok, response}` - Parsed response from the LLM
    - `{:error, :capacity_exceeded}` - Rate limit exceeded
    - `{:error, :bad_api_key}` - Invalid API key
    - `{:error, status}` - HTTP error status
    - `{:error, reason}` - Other errors

  ## Example

      iex> provider = %Roda.LLM.Provider{provider_type: :openai, api_key: "key", api_base_url: "https://api.openai.com", model: "gpt-4"}
      iex> messages = [%{role: "user", content: "Hello!"}]
      iex> Roda.LLM.chat_completion(provider, messages)
      {:ok, %{content: "Hello! How can I help you?"}}
  """
  def chat_completion(%Provider{} = provider, message) do
    adapter = get_adapter(provider)

    Logger.debug("Begin")

    response =
      adapter.module.chat_url(provider)
      |> Req.post(
        headers: adapter.module.headers(provider),
        receive_timeout: 600_000,
        # json: %{model: provider.model, max_tokens: 64000, messages: message}
        json: %{model: provider.model, messages: message}
      )

    Logger.debug("Request done #{inspect(response)}")

    with {:ok, %{body: body}} <- response do
      adapter.module.parse_response_for_mode(:raw, body)
    else
      {:ok, %{status: 429}} ->
        {:error, :capacity_exceeded}

      {:ok, %{status: 401}} ->
        {:error, :bad_api_key}

      {:ok, %{status: status}} ->
        {:error, status}

      error ->
        {:error, error}
    end
  end

  def generate_object(%Provider{} = provider, prompt, schema) do
    ReqLLM.generate_object(
      "#{provider.provider_type}:#{provider.model}",
      prompt,
      schema,
      api_key: provider.api_key,
      temperature: 0.1,
      receive_timeout: 180_000
    )
  end

  def chat(%Provider{} = provider, message, opts \\ []) do
    ReqLLM.generate_text!(
      "#{provider.provider_type}:#{provider.model}",
      message,
      Keyword.merge([api_key: provider.api_key], opts)
    )
  end

  @doc """
  Generates embeddings for text content.

  Accepts either a single string or a list of strings.

  ## Parameters
    - `provider`: The Provider struct with API credentials
    - `content`: String or list of strings to embed

  ## Returns
    - `{:ok, embeddings}` - List of embedding vectors
    - `{:error, ...}`

  ## Example
      iex(25)> LLM.embeddings(p, ["couscous", "couscous2"])
      {:ok, [
       %{"embedding" => [0.03162451, -0.008663174, -7.6731225e-4, ...]},
       ...
      ]}
  """
  def embeddings(provider, content) when is_binary(content) do
    embeddings(provider, [content])
  end

  def embeddings(provider, content) do
    adapter =
      get_adapter(provider)

    response =
      adapter.module.embeddings(provider)
      |> Req.post(
        headers: adapter.module.headers(provider),
        receive_timeout: 60_000,
        json: %{model: provider.model, input: content}
      )

    with {:ok, %{status: 200, body: body}} <- response,
         content <- adapter.module.parse_response_for_mode(:model, body) do
      content
    else
      {:ok, %{status: 429}} ->
        {:error, :capacity_exceeded}

      {:ok, %{status: 401}} ->
        {:error, :bad_api_key}

      {:ok, %{status: status}} ->
        {:error, status}

      _ ->
        {:error, :bad_url}
    end
  end

  @doc """
  Transcribes audio to text using the LLM provider.

  ## Parameters
    - `provider`: The Provider struct with API credentials
    - `audio_binary`: Binary content of the audio file (webm format)

  ## Returns
    - `{:ok, text}` - Transcribed text
    - `{:error, message}` - Error message with details

  ## Example

      iex> provider = %Roda.LLM.Provider{provider_type: :openai, api_key: "key", api_base_url: "https://api.openai.com", model: "whisper-1"}
      iex> audio_data = File.read!("audio.webm")
      iex> Roda.LLM.audio_transcribe(provider, audio_data)
      {:ok, "This is the transcribed text from the audio."}
  """
  def audio_transcribe(
        %Provider{} = provider,
        audio_binary
      ) do
    file_part = %Multipart.Part{
      body: audio_binary,
      headers: [
        {"content-disposition", "form-data; name=\"file\"; filename=\"audio.webm\""},
        {"content-type", "audio/webm"}
      ]
    }

    multipart =
      Multipart.new()
      |> Multipart.add_part(file_part)
      |> Multipart.add_part(Multipart.Part.text_field(provider.model, :model))

    headers =
      [
        {"authorization", "Bearer #{provider.api_key}"},
        {"content-type", Multipart.content_type(multipart, "multipart/form-data")}
      ]

    case Req.post("#{provider.api_base_url}/v1/audio/transcriptions",
           headers: headers,
           body: Multipart.body_stream(multipart)
         ) do
      {:ok, %{status: 200, body: %{"text" => text}}} ->
        {:ok, text}

      {:ok, %{status: status, body: body}} ->
        {:error, "API error #{status}: #{inspect(body)}"}

      {:error, reason} ->
        {:error, reason}
    end
  end

  def chat_stream(provider, prompt) do
    {:ok, response} =
      ReqLLM.Generation.stream_text("#{provider.provider_type}:#{provider.model}", prompt,
        api_key: provider.api_key
      )

    ReqLLM.StreamResponse.tokens(response) |> Enum.each(&IO.write/1)
  end

  @doc """
  Streams chat completion responses.

  Returns a Stream that emits chunks as they arrive from the LLM provider.

  ## Parameters
    - `provider`: The Provider struct with API credentials
    - `messages`: List of messages in format [%{role: "user", content: "..."}]

  ## Stream emits
    - `{:chunk, text}` - A chunk of the response
    - `{:done}` - Stream completed successfully
    - `{:error, reason}` - An error occurred

  ## Example

      iex> provider = %Roda.LLM.Provider{provider_type: :openai, api_key: "key", api_base_url: "https://api.openai.com", model: "gpt-4"}
      iex> messages = [%{role: "user", content: "Tell me a story"}]
      iex> provider |> Roda.LLM.chat_completion_stream(messages) |> Enum.each(fn
      ...>   {:chunk, text} -> IO.write(text)
      ...>   {:done} -> IO.puts("\\nDone!")
      ...>   {:error, reason} -> IO.puts("Error: {inspect(reason)}")
      ...> end)
  """
  def chat_completion_stream(%Provider{} = provider, messages) do
    adapter = get_adapter(provider)
    url = adapter.module.chat_url(provider)
    body = adapter.module.build_stream_body(provider, messages)

    pid = self()
    ref = make_ref()

    Stream.resource(
      # Start function: lance la requête HTTP streaming
      fn ->
        Task.async(fn ->
          try do
            result =
              url
              |> Req.post(
                headers: adapter.module.headers(provider),
                json: body,
                receive_timeout: 600_000,
                into: fn
                  {:data, data}, {req, resp} ->
                    send(pid, {ref, :data, data})
                    {:cont, {req, resp}}

                  other, acc ->
                    send(pid, {ref, :other, other})
                    {:cont, acc}
                end
              )
              |> IO.inspect(label: " RR")

            case result do
              {:ok, %{status: 200}} ->
                send(pid, {ref, :done})

              {:ok, %{status: 429}} ->
                send(pid, {ref, :error, :rate_limit_exceeded})

              {:ok, %{status: 401}} ->
                send(pid, {ref, :error, :bad_api_key})

              {:ok, %{status: status}} when status >= 500 ->
                send(pid, {ref, :error, :server_error})

              {:ok, %{status: status}} ->
                send(pid, {ref, :error, {:http_error, status}})

              {:error, reason} ->
                send(pid, {ref, :error, reason})
            end
          rescue
            e ->
              Logger.error("Stream error: #{inspect(e)}")
              send(pid, {ref, :error, Exception.message(e)})
          end
        end)
      end,
      # Next function: reçoit et parse les chunks SSE
      fn task ->
        receive do
          {^ref, :data, data} ->
            chunks = parse_and_extract_chunks(data, adapter)
            {chunks, task}

          {^ref, :done} ->
            {:halt, task}

          {^ref, :error, reason} ->
            {[{:error, reason}], task}

          {^ref, :other, _} ->
            {[], task}
        after
          100 ->
            if Process.alive?(task.pid) do
              {[], task}
            else
              {:halt, task}
            end
        end
      end,
      # After function: cleanup
      fn _task -> nil end
    )
    |> Stream.concat([{:done}])
  end

  # Parses SSE data and extracts chunks from the LLM stream response
  defp parse_and_extract_chunks(data, adapter) do
    data
    |> String.split("\n")
    |> Enum.filter(&String.starts_with?(&1, "data: "))
    |> Enum.map(&String.replace_prefix(&1, "data: ", ""))
    |> Enum.reject(&(&1 == "[DONE]"))
    |> Enum.flat_map(fn json_str ->
      case Jason.decode(json_str) do
        {:ok, parsed} ->
          case adapter.module.parse_stream_chunk_for_mode(:raw, parsed) do
            chunk when is_binary(chunk) and chunk != "" -> [{:chunk, chunk}]
            _ -> []
          end

        {:error, _} ->
          []
      end
    end)
  end

  @doc """
  Gets the adapter module for the given provider.

  ## Parameters
    - `provider`: The Provider struct

  ## Returns
    - Adapter configuration map with `:id` and `:module` keys

  ## Example

      iex> provider = %Roda.LLM.Provider{provider_type: :openai}
      iex> Roda.LLM.get_adapter(provider)
      %{id: :openai, module: Roda.LLM.Adapters.OpenAI}
  """
  def get_adapter(provider) do
    list_adapter()
    |> Enum.find(&(Map.get(&1, :id) == provider.provider_type))
  end

  @doc """
  Lists all available LLM adapters.

  Discovers all adapter modules in the `Roda.LLM.Adapters` namespace
  and returns their default configurations.

  ## Returns
    - List of adapter configuration maps

  ## Example

      iex> Roda.LLM.list_adapter()
      [
        %{id: :openai, module: Roda.LLM.Adapters.OpenAI, ...},
        %{id: :anthropic, module: Roda.LLM.Adapters.Anthropic, ...}
      ]
  """
  def list_adapter() do
    adapters()
    |> Enum.map(fn module ->
      module.default_config()
    end)
  end

  # Discovers all adapter modules in the application
  defp adapters() do
    :application.get_key(:roda, :modules)
    |> then(fn
      {:ok, all_modules} -> all_modules
      _ -> []
    end)
    |> Enum.filter(fn module ->
      String.starts_with?("#{module}", "Elixir.Roda.LLM.Adapters")
    end)
  end
end
