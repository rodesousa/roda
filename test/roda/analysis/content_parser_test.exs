defmodule Roda.Analysis.ContentParserTest do
  use ExUnit.Case, async: true

  alias Roda.Analysis.ContentParser

  describe "parse_tool_refs/1" do
    test "returns empty string for nil input" do
      assert ContentParser.parse_tool_refs(nil) == ""
    end

    test "returns empty string for empty input" do
      assert ContentParser.parse_tool_refs("") == ""
    end

    test "returns unchanged text without tool refs" do
      text = "This is some text without any tool references."
      assert ContentParser.parse_tool_refs(text) == text
    end

    test "converts single tool ref to clickable anchor" do
      input = "[83.3% referendums](#tool:0:pole:0)"
      result = ContentParser.parse_tool_refs(input)

      assert result =~ ~s(class="tool-ref)
      assert result =~ ~s(data-tool-index="0")
      assert result =~ ~s(data-pole-index="0")
      assert result =~ "83.3% referendums"
      assert result =~ "link link-primary"
      assert result =~ "<a href=\"#\""
    end

    test "converts tool ref embedded in text" do
      input = "Selon notre analyse, [83.3% des participants](#tool:0:pole:0) sont favorables."
      result = ContentParser.parse_tool_refs(input)

      assert result =~ "Selon notre analyse, <a"
      assert result =~ "</a> sont favorables."
      assert result =~ ~s(data-tool-index="0")
    end

    test "handles multiple tool refs in same content" do
      input = """
      D'une part, [60% sont pour](#tool:0:pole:0) le projet.
      D'autre part, [40% sont contre](#tool:0:pole:1) le projet.
      Sur un autre sujet, [75% approuvent](#tool:1:pole:0) la mesure.
      """

      result = ContentParser.parse_tool_refs(input)

      # Count occurrences of tool-ref class
      count = length(Regex.scan(~r/class="tool-ref/, result))
      assert count == 3

      # Verify different indices
      assert result =~ ~s(data-tool-index="0" data-pole-index="0")
      assert result =~ ~s(data-tool-index="0" data-pole-index="1")
      assert result =~ ~s(data-tool-index="1" data-pole-index="0")
    end

    test "handles double-digit indices" do
      input = "[Some stat](#tool:12:pole:34)"
      result = ContentParser.parse_tool_refs(input)

      assert result =~ ~s(data-tool-index="12")
      assert result =~ ~s(data-pole-index="34")
    end

    test "does not match invalid formats" do
      # Missing hash
      invalid1 = "[text](tool:0:pole:0)"
      assert ContentParser.parse_tool_refs(invalid1) == invalid1

      # Wrong separator
      invalid2 = "[text](#tool-0-pole-0)"
      assert ContentParser.parse_tool_refs(invalid2) == invalid2

      # Missing pole
      invalid3 = "[text](#tool:0)"
      assert ContentParser.parse_tool_refs(invalid3) == invalid3

      # Non-numeric indices
      invalid4 = "[text](#tool:abc:pole:def)"
      assert ContentParser.parse_tool_refs(invalid4) == invalid4
    end

    test "escapes HTML in text to prevent XSS" do
      input = "[<script>alert('xss')</script>](#tool:0:pole:0)"
      result = ContentParser.parse_tool_refs(input)

      refute result =~ "<script>"
      assert result =~ "&lt;script&gt;"
    end

    test "preserves special characters in text" do
      input = "[83,3% des participants (n=120)](#tool:0:pole:0)"
      result = ContentParser.parse_tool_refs(input)

      assert result =~ "83,3% des participants (n=120)"
    end
  end

  describe "build_clickable_link/3" do
    test "builds correct anchor element" do
      result = ContentParser.build_clickable_link("Test", "1", "2")

      assert result == """
             <a href="#" class="tool-ref link link-primary cursor-pointer hover:underline" data-tool-index="1" data-pole-index="2">Test</a>
             """
             |> String.trim()
    end

    test "escapes dangerous HTML" do
      result = ContentParser.build_clickable_link("<b>bold</b>", "0", "0")
      assert result =~ "&lt;b&gt;bold&lt;/b&gt;"
      refute result =~ "<b>bold</b>"
    end
  end

  describe "build_clickable_span/3 (backwards compatibility)" do
    test "delegates to build_clickable_link" do
      result = ContentParser.build_clickable_span("Test", "1", "2")

      assert result =~ "tool-ref"
      assert result =~ ~s(data-tool-index="1")
      assert result =~ ~s(data-pole-index="2")
    end
  end
end
