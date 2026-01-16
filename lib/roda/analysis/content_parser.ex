defmodule Roda.Analysis.ContentParser do
  @moduledoc """
  Parses analysis content to convert tool reference links into clickable elements.

  Transforms markdown-style links `[text](#tool:X:pole:Y)` into clickable anchor
  elements with data attributes. These are then captured by JavaScript hooks
  to trigger the `apply_analysis_filter` LiveView event.

  ## How it works

  1. Parser replaces `[text](#tool:X:pole:Y)` with `<a>` tags containing data attributes
  2. The MarkdownCitations hook detects clicks on these links
  3. On click, pushEvent("apply_analysis_filter", {tool_index, pole_index}) is called
  4. LiveView handles the event and filters the data grid

  ## Example

      iex> ContentParser.parse_tool_refs("[83.3% referendums](#tool:0:pole:0)")
      "<a href=\\"#\\" class=\\"tool-ref link link-primary cursor-pointer hover:underline\\" data-tool-index=\\"0\\" data-pole-index=\\"0\\">83.3% referendums</a>"
  """

  @doc """
  Parses tool reference links in content and converts them to clickable anchors.

  ## Parameters

  - `content` - The markdown content containing tool reference links

  ## Returns

  The content with tool reference links replaced by clickable `<a>` elements
  with data attributes for tool_index and pole_index.

  ## Example

      iex> ContentParser.parse_tool_refs("Selon notre analyse, [83.3% des participants](#tool:0:pole:0) sont favorables.")
      "Selon notre analyse, <a href=\\"#\\" class=\\"tool-ref link link-primary cursor-pointer hover:underline\\" data-tool-index=\\"0\\" data-pole-index=\\"0\\">83.3% des participants</a> sont favorables."

      iex> ContentParser.parse_tool_refs("Texte sans liens")
      "Texte sans liens"

      iex> ContentParser.parse_tool_refs(nil)
      ""
  """
  @spec parse_tool_refs(String.t() | nil) :: String.t()
  def parse_tool_refs(nil), do: ""
  def parse_tool_refs(""), do: ""

  def parse_tool_refs(content) when is_binary(content) do
    # Regex to match [text](#tool:X:pole:Y) format
    # Captures: 1=text, 2=tool_index, 3=pole_index
    regex = ~r/\[([^\]]+)\]\(#tool:(\d+):pole:(\d+)\)/

    Regex.replace(regex, content, fn _full, text, tool_index, pole_index ->
      build_clickable_link(text, tool_index, pole_index)
    end)
  end

  @doc """
  Builds an HTML anchor element with data attributes for filtering.

  The anchor has:
  - class="tool-ref" for easy JS selection
  - data-tool-index and data-pole-index for the filter parameters
  - DaisyUI link styling classes

  ## Example

      iex> ContentParser.build_clickable_link("83.3%", "0", "1")
      "<a href=\\"#\\" class=\\"tool-ref link link-primary cursor-pointer hover:underline\\" data-tool-index=\\"0\\" data-pole-index=\\"1\\">83.3%</a>"
  """
  @spec build_clickable_link(String.t(), String.t(), String.t()) :: String.t()
  def build_clickable_link(text, tool_index, pole_index) do
    # Escape the text to prevent XSS
    escaped_text = Phoenix.HTML.html_escape(text) |> Phoenix.HTML.safe_to_string()

    """
    <a href="#" class="tool-ref link link-primary cursor-pointer hover:underline" data-tool-index="#{tool_index}" data-pole-index="#{pole_index}">#{escaped_text}</a>
    """
    |> String.trim()
  end

  # Keep old function name as alias for backwards compatibility
  @doc false
  def build_clickable_span(text, tool_index, pole_index) do
    build_clickable_link(text, tool_index, pole_index)
  end
end
