defmodule RodaWeb.ExportController do
  @moduledoc """
  Controller for exporting data from Lucille5 analysis.

  Exports:
  - CSV: Filtered testimonies with columns (id, quote, city, department, region)
  - PDF: Full analysis report with methodology, prompt, report, and explorer sections
  """
  use RodaWeb, :controller

  require Logger

  NimbleCSV.define(ExportCSV, separator: ",", escape: "\"")

  @doc """
  Exports filtered rows as CSV.

  Expects a token query parameter that references cached rows.

  ## Example

      GET /export/csv?token=abc-123-...
  """
  def csv(conn, %{"token" => token}) do
    case RodaWeb.ExportCache.pop(token) do
      {:ok, rows} ->
        csv_content = generate_csv(rows)
        filename = "export_#{Date.utc_today()}.csv"

        conn
        |> put_resp_content_type("text/csv; charset=utf-8")
        |> put_resp_header("content-disposition", "attachment; filename=\"#{filename}\"")
        |> send_resp(200, csv_content)

      :error ->
        Logger.warning("Export CSV failed: token not found or expired")

        conn
        |> put_status(410)
        |> json(%{error: "Export expired or not found"})
    end
  end

  def csv(conn, _params) do
    conn
    |> put_status(400)
    |> json(%{error: "Missing token parameter"})
  end

  @doc """
  Exports analysis as PDF.

  Expects analysis_id as query parameter.
  """
  def pdf(conn, %{"analysis_id" => analysis_id}) do
    case load_analysis(analysis_id) do
      nil ->
        conn
        |> put_status(404)
        |> json(%{error: "Analysis not found"})

      analysis ->
        html = render_pdf_html(analysis)

        case ChromicPDF.print_to_pdf({:html, html}, print_to_pdf_opts()) do
          {:ok, pdf_base64} ->
            # ChromicPDF returns Base64-encoded content by default
            pdf_binary = Base.decode64!(pdf_base64)
            filename = "rapport_#{Date.utc_today()}.pdf"

            conn
            |> put_resp_content_type("application/pdf")
            |> put_resp_header("content-disposition", "attachment; filename=\"#{filename}\"")
            |> send_resp(200, pdf_binary)

          {:error, reason} ->
            Logger.error("PDF generation failed: #{inspect(reason)}")

            conn
            |> put_status(500)
            |> json(%{error: "PDF generation failed"})
        end
    end
  end

  def pdf(conn, _params) do
    conn
    |> put_status(400)
    |> json(%{error: "Missing analysis_id parameter"})
  end

  # ============================================
  # CSV Generation
  # ============================================

  defp generate_csv(rows) do
    headers = ["id", "citation", "ville", "departement", "region"]

    data_rows =
      Enum.map(rows, fn row ->
        [
          row["id"] || "",
          row["quote"] || "",
          row["city"] || "",
          row["department"] || "",
          row["region"] || ""
        ]
      end)

    # Add BOM for Excel UTF-8 compatibility
    bom = <<0xEF, 0xBB, 0xBF>>
    csv_data = ExportCSV.dump_to_iodata([headers | data_rows])

    bom <> IO.iodata_to_binary(csv_data)
  end

  # ============================================
  # PDF Generation
  # ============================================

  defp load_analysis(analysis_id) do
    Roda.Repo.get(Roda.Graph.Node, analysis_id)
  end

  defp render_pdf_html(analysis) do
    metadata = analysis.metadata || %{}
    title = metadata["title"] || "Rapport d'analyse"
    prompt = metadata["prompt"] || ""
    # Report content is stored in "content" key
    report = metadata["content"] || ""
    # Explorer results are in payload.tools.explore
    explore_data = get_in(metadata, ["payload", "tools", "explore"]) || %{}
    explore_results = explore_data["results"] || []
    explore_concepts = explore_data["concepts"] || []

    """
    <!DOCTYPE html>
    <html lang="fr">
    <head>
      <meta charset="UTF-8">
      <title>#{escape_html(title)}</title>
      <style>
        * {
          box-sizing: border-box;
        }
        body {
          font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
          line-height: 1.6;
          color: #1f2937;
          padding: 2rem;
          max-width: 210mm;
          margin: 0 auto;
        }
        h1 {
          color: #111827;
          border-bottom: 3px solid #3b82f6;
          padding-bottom: 0.5rem;
          margin-bottom: 2rem;
        }
        h2 {
          color: #374151;
          margin-top: 2rem;
          padding-top: 1rem;
          border-top: 1px solid #e5e7eb;
        }
        h3 {
          color: #4b5563;
          margin-top: 1.5rem;
        }
        .section {
          page-break-inside: avoid;
          margin-bottom: 2rem;
        }
        .prompt-box {
          background: #f3f4f6;
          border-left: 4px solid #3b82f6;
          padding: 1rem;
          font-family: monospace;
          font-size: 0.875rem;
          white-space: pre-wrap;
          overflow-wrap: break-word;
        }
        .report-content {
          background: #fefefe;
        }
        .report-content p {
          margin-bottom: 1rem;
        }
        .tool-result {
          background: #f9fafb;
          border: 1px solid #e5e7eb;
          border-radius: 8px;
          padding: 1rem;
          margin-bottom: 1rem;
        }
        .tool-name {
          font-weight: 600;
          color: #3b82f6;
          margin-bottom: 0.5rem;
        }
        .pole-list {
          display: flex;
          flex-wrap: wrap;
          gap: 0.5rem;
          margin: 0.5rem 0;
        }
        .pole-badge {
          background: #dbeafe;
          color: #1e40af;
          padding: 0.25rem 0.75rem;
          border-radius: 9999px;
          font-size: 0.875rem;
        }
        .distribution-table {
          width: 100%;
          border-collapse: collapse;
          margin-top: 1rem;
        }
        .distribution-table th,
        .distribution-table td {
          border: 1px solid #e5e7eb;
          padding: 0.5rem;
          text-align: left;
        }
        .distribution-table th {
          background: #f9fafb;
        }
        .bar {
          background: #3b82f6;
          height: 20px;
          border-radius: 4px;
        }
        .result-meta {
          font-size: 0.875rem;
          color: #6b7280;
          margin: 0.5rem 0;
        }
        .concepts-grid {
          display: grid;
          gap: 1rem;
        }
        .concept-card {
          background: #f9fafb;
          border: 1px solid #e5e7eb;
          border-radius: 8px;
          padding: 1rem;
        }
        .concept-header {
          display: flex;
          align-items: center;
          gap: 0.5rem;
          margin-bottom: 0.5rem;
        }
        .concept-number {
          background: #3b82f6;
          color: white;
          width: 24px;
          height: 24px;
          border-radius: 50%;
          display: flex;
          align-items: center;
          justify-content: center;
          font-size: 0.75rem;
          font-weight: bold;
        }
        .concept-description {
          color: #4b5563;
          margin: 0.5rem 0;
        }
        .concept-quote {
          border-left: 3px solid #3b82f6;
          padding-left: 1rem;
          margin: 0.5rem 0;
          font-style: italic;
          color: #6b7280;
        }
        .footer {
          margin-top: 3rem;
          padding-top: 1rem;
          border-top: 1px solid #e5e7eb;
          font-size: 0.75rem;
          color: #9ca3af;
          text-align: center;
        }
        @media print {
          body { padding: 0; }
          .section { page-break-inside: avoid; }
        }
      </style>
    </head>
    <body>
      <h1>#{escape_html(title)}</h1>

      <div class="section">
        <h2>1. Méthodologie</h2>
        <p>Les témoignages sont transformés en vecteurs mathématiques (embeddings) qui capturent leur sens sémantique. Cette représentation permet de mesurer la similarité entre les témoignages et les différentes positions identifiées.</p>
        <p>Pour chaque question d'analyse, nous calculons la proximité de chaque témoignage avec les différents pôles d'opinion, puis le classons dans le pôle le plus proche.</p>
      </div>

      <div class="section">
        <h2>2. Prompt utilisé</h2>
        <div class="prompt-box">#{escape_html(prompt)}</div>
      </div>

      <div class="section">
        <h2>3. Rapport</h2>
        <div class="report-content">#{markdown_to_html(report)}</div>
      </div>

      <div class="section">
        <h2>4. Explorer - Concepts clés</h2>
        #{render_concepts(explore_concepts)}
      </div>

      <div class="section">
        <h2>5. Explorer - Distribution des opinions</h2>
        #{render_explore_results(explore_results)}
      </div>

      <div class="footer">
        <p>Rapport généré le #{Date.utc_today()} avec Roda Studio v5</p>
      </div>
    </body>
    </html>
    """
  end

  # ============================================
  # Render Concepts
  # ============================================

  defp render_concepts([]), do: "<p>Aucun concept identifié.</p>"

  defp render_concepts(concepts) do
    concepts_html =
      concepts
      |> Enum.with_index(1)
      |> Enum.map(fn {concept, idx} ->
        label = concept["label"] || "Concept #{idx}"
        description = concept["description"] || ""
        quote = concept["quote_from_report"] || ""

        """
        <div class="concept-card">
          <div class="concept-header">
            <span class="concept-number">#{idx}</span>
            <strong>#{escape_html(label)}</strong>
          </div>
          <p class="concept-description">#{escape_html(description)}</p>
          #{if quote != "", do: "<blockquote class=\"concept-quote\">\"#{escape_html(quote)}\"</blockquote>", else: ""}
        </div>
        """
      end)
      |> Enum.join("\n")

    """
    <div class="concepts-grid">
      #{concepts_html}
    </div>
    """
  end

  # ============================================
  # Render Explore Results (Opinion Distribution)
  # ============================================

  defp render_explore_results([]), do: "<p>Aucune analyse de distribution disponible.</p>"

  defp render_explore_results(results) do
    results
    |> Enum.map(&render_single_result/1)
    |> Enum.join("\n")
  end

  defp render_single_result(%{"topic" => topic, "opinions" => opinions} = result) do
    total = result["filtered_count"] || result["total_analyzed"] || 0
    type_label = if result["type"] == "binary", do: "Classification binaire", else: "Distribution"

    opinion_badges =
      opinions
      |> Enum.map(fn op ->
        label = op["label"] || "?"
        "<span class=\"pole-badge\">#{escape_html(label)}</span>"
      end)
      |> Enum.join("")

    distribution_rows =
      opinions
      |> Enum.map(fn op ->
        label = op["label"] || "?"
        count = op["count"] || 0
        percentage = if total > 0, do: Float.round(count / total * 100, 1), else: 0

        """
        <tr>
          <td>#{escape_html(label)}</td>
          <td>#{count}</td>
          <td>#{percentage}%</td>
          <td><div class="bar" style="width: #{percentage}%"></div></td>
        </tr>
        """
      end)
      |> Enum.join("")

    """
    <div class="tool-result">
      <div class="tool-name">#{escape_html(topic)} — #{type_label}</div>
      <div class="pole-list">#{opinion_badges}</div>
      <p class="result-meta">#{total} témoignages analysés</p>
      <table class="distribution-table">
        <thead>
          <tr>
            <th>Opinion</th>
            <th>Nombre</th>
            <th>%</th>
            <th>Distribution</th>
          </tr>
        </thead>
        <tbody>
          #{distribution_rows}
        </tbody>
      </table>
    </div>
    """
  end

  defp render_single_result(_), do: ""

  defp escape_html(nil), do: ""

  defp escape_html(text) when is_binary(text) do
    text
    |> String.replace("&", "&amp;")
    |> String.replace("<", "&lt;")
    |> String.replace(">", "&gt;")
    |> String.replace("\"", "&quot;")
  end

  defp escape_html(other), do: escape_html(to_string(other))

  defp markdown_to_html(nil), do: ""

  defp markdown_to_html(markdown) when is_binary(markdown) do
    # Simple markdown to HTML conversion for basic formatting
    markdown
    |> escape_html()
    |> String.replace(~r/\*\*(.+?)\*\*/, "<strong>\\1</strong>")
    |> String.replace(~r/\*(.+?)\*/, "<em>\\1</em>")
    |> String.replace(~r/^### (.+)$/m, "<h3>\\1</h3>")
    |> String.replace(~r/^## (.+)$/m, "<h3>\\1</h3>")
    |> String.replace(~r/^# (.+)$/m, "<h3>\\1</h3>")
    |> String.replace(~r/^- (.+)$/m, "<li>\\1</li>")
    |> String.replace(~r/(<li>.+<\/li>\n?)+/, "<ul>\\0</ul>")
    |> String.replace("\n\n", "</p><p>")
    |> then(&"<p>#{&1}</p>")
  end

  defp markdown_to_html(other), do: markdown_to_html(to_string(other))

  defp print_to_pdf_opts do
    [
      print_to_pdf: %{
        preferCSSPageSize: true,
        printBackground: true,
        marginTop: 0.5,
        marginBottom: 0.5,
        marginLeft: 0.5,
        marginRight: 0.5
      }
    ]
  end
end
