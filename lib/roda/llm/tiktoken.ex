defmodule Roda.LLM.Tiktoken do
  @moduledoc """
  Estimates token counts for LLM context management.
  """

  @context_windows %{
    "gpt-4o" => 128_000,
    "gpt-4o-mini" => 128_000,
    "gpt-4-turbo" => 128_000,
    "gpt-4" => 8_192,
    "gpt-3.5-turbo" => 16_385,
    "claude-3-opus" => 200_000,
    "claude-3-sonnet" => 200_000,
    "claude-3-haiku" => 200_000
  }

  @doc """
  Estimates token count using ~4 characters per token.

  ## Example

      iex> Roda.LLM.Tiktoken.estimate("Hello world")
      2
  """
  def estimate(text) do
    div(String.length(text), 4)
  end

  @doc """
  Estimates tokens for a list of texts.

  ## Example

      iex> Roda.LLM.Tiktoken.estimate_batch(["Hello", "World"])
      [1, 1]
  """
  def estimate_batch(texts) when is_list(texts) do
    Enum.map(texts, &estimate/1)
  end

  @doc """
  Returns estimated token count and whether it fits in context.

  ## Example

      iex> Roda.LLM.Tiktoken.analyze("Hello world", "gpt-4o-mini")
      %{tokens: 2, fits: true, max: 128000, available: 123904, usage_percent: 0.0}
  """
  def analyze(text, model \\ "gpt-4o-mini", reserve_for_output \\ 4096) do
    max_tokens = Map.get(@context_windows, model, 128_000)
    available = max_tokens - reserve_for_output
    token_count = estimate(text)

    %{
      tokens: token_count,
      fits: token_count <= available,
      max: max_tokens,
      available: available,
      usage_percent: Float.round(token_count / available * 100, 1)
    }
  end

  @doc """
  Calculates optimal batch size for a list of texts.

  ## Example

      iex> Roda.LLM.Tiktoken.optimal_batch_size(["text1", "text2"], max_input: 50_000)
      2
  """
  def optimal_batch_size(texts, opts \\ []) do
    max_input_tokens = Keyword.get(opts, :max_input, 50_000)

    {batch_size, _total} =
      texts
      |> estimate_batch()
      |> Enum.with_index(1)
      |> Enum.reduce_while({0, 0}, fn {count, idx}, {_size, total} ->
        new_total = total + count

        if new_total <= max_input_tokens do
          {:cont, {idx, new_total}}
        else
          {:halt, {idx - 1, total}}
        end
      end)

    max(batch_size, 1)
  end

  @doc """
  Returns the context window size for a model.

  ## Example

      iex> Roda.LLM.Tiktoken.context_window("gpt-4o")
      128000
  """
  def context_window(model) do
    Map.get(@context_windows, model, 128_000)
  end

  @doc """
  Recursively reduces a list until the built string fits in context.

  Takes a list and a builder function. If the result is too large,
  removes `step` elements and retries until it fits.

  ## Parameters
    - `list`: The list of items to process
    - `builder_fn`: Function that takes the list and returns a string
    - `model`: The model name (default: "gpt-4o-mini")
    - `opts`: Options
      - `:step` - Number of elements to remove each iteration (default: 50)
      - `:reserve` - Tokens to reserve for output (default: 8000)

  ## Example

      iex> quotes = ["quote1", "quote2", ...]
      iex> Roda.LLM.Tiktoken.fit_to_context(quotes, fn q -> Enum.join(q, "\\n") end)
      {:ok, "quote1\\nquote2...", 150}
  """
  def fit_to_context(list, builder_fn, opts \\ [])

  def fit_to_context([], _builder_fn, _opts), do: {:error, :empty_list}

  def fit_to_context(list, builder_fn, opts) do
    step = Keyword.get(opts, :step, 50)
    reserve = Keyword.get(opts, :reserve, 8000)
    max_tokens = 115_000

    do_fit_to_context(list, builder_fn, max_tokens, step)
  end

  defp do_fit_to_context(list, builder_fn, max_tokens, step) when length(list) > 0 do
    text = builder_fn.(list)
    tokens = estimate(text)
      tokens
      |> IO.inspect(label: "ESTIMATION: ")

    if tokens <= max_tokens do
      {:ok, text, length(list)}
    else
      # Remove `step` elements and retry
      reduced = Enum.take(list, max(length(list) - step, 1))
      do_fit_to_context(reduced, builder_fn, max_tokens, step)
    end
  end

  defp do_fit_to_context(_, _, _, _), do: {:error, :cannot_fit}
end
