# Cas d'usage des Données Structurées d'Analyse

Ce document décrit concrètement comment utiliser les données structurées (JSON) générées par l'analyse des témoignages.

## Vue d'ensemble

**Sans structuration** : Texte narratif uniquement → difficile à exploiter, impossible à agréger, pas de visualisation

**Avec structuration** : Données exploitables → dashboards, alertes, KPI, exports, benchmarking, prédiction

---

## 1. Dashboards / Visualisations temporelles

### Description
Afficher l'évolution des thèmes QVCT dans le temps avec des graphiques interactifs.

### Importance: ⭐⭐⭐⭐⭐ | Complexité: ⭐⭐⭐

### Implémentation

```elixir
defmodule RodaWeb.Live.Orga.AnalyticsDashboardLive do
  use RodaWeb, :live_view

  def mount(%{"project_id" => project_id}, _session, socket) do
    # Récupérer les 12 derniers mois d'analyses
    analyses = Roda.Analyses.list_monthly_analyses(project_id, last: 12)

    # Extraire les données pour les graphiques
    chart_data = %{
      # Évolution de l'intensité par thème
      themes_evolution: build_themes_timeline(analyses),

      # Nombre d'alertes par mois
      alerts_timeline: build_alerts_timeline(analyses),

      # Sentiment général
      sentiment_trend: build_sentiment_trend(analyses)
    }

    {:ok, assign(socket, chart_data: chart_data)}
  end

  defp build_themes_timeline(analyses) do
    # Pour chaque thème, tracer l'évolution de son intensité
    analyses
    |> Enum.flat_map(& &1.themes)
    |> Enum.group_by(& &1["name"])
    |> Enum.map(fn {theme_name, theme_data} ->
      %{
        name: theme_name,
        data: Enum.map(theme_data, fn t ->
          %{
            x: t["period"],
            y: t["period_2"]["intensity"]
          }
        end)
      }
    end)
  end

  defp build_alerts_timeline(analyses) do
    Enum.map(analyses, fn analysis ->
      %{
        period: analysis.period,
        high: Enum.count(analysis.alerts, &(&1["level"] == "high")),
        medium: Enum.count(analysis.alerts, &(&1["level"] == "medium")),
        low: Enum.count(analysis.alerts, &(&1["level"] == "low"))
      }
    end)
  end

  defp build_sentiment_trend(analyses) do
    Enum.map(analyses, fn analysis ->
      positive = Enum.count(analysis.themes, &(&1["period_2"]["sentiment"] == "positif"))
      negative = Enum.count(analysis.themes, &(&1["period_2"]["sentiment"] == "négatif"))
      total = length(analysis.themes)

      %{
        period: analysis.period,
        score: (positive - negative) / total * 100
      }
    end)
  end
end
```

### Template HEEx

```heex
<div class="container mx-auto p-6">
  <h1 class="text-3xl font-bold mb-6">{gettext("Tableau de bord QVCT")}</h1>

  <div class="grid grid-cols-2 gap-6">
    <!-- Graphique ligne : évolution intensité des thèmes -->
    <.card title={gettext("Évolution des thèmes")}>
      <.line_chart data={@chart_data.themes_evolution} />
    </.card>

    <!-- Graphique barres : alertes par mois -->
    <.card title={gettext("Alertes QVCT")}>
      <.bar_chart data={@chart_data.alerts_timeline} />
    </.card>

    <!-- Graphique ligne : sentiment général -->
    <.card title={gettext("Tendance du sentiment")}>
      <.line_chart data={@chart_data.sentiment_trend} />
    </.card>

    <!-- Heatmap : intensité par thème et mois -->
    <.card title={gettext("Heatmap thèmes")}>
      <.heatmap data={@chart_data.themes_evolution} />
    </.card>
  </div>
</div>
```

---

## 2. Alertes automatiques en temps réel

### Description
Détecter automatiquement les situations critiques et notifier les parties prenantes (CSE, direction, élus).

### Importance: ⭐⭐⭐⭐⭐ | Complexité: ⭐⭐

### Implémentation

```elixir
defmodule Roda.Analyses.AlertMonitor do
  @doc """
  Checks for critical alerts after each analysis and notifies stakeholders.

  ## Example

      iex> AlertMonitor.process_alerts(analysis)
      {:ok, 3}  # 3 notifications envoyées
  """
  def process_alerts(%Roda.Analyses.MonthlyAnalysis{} = analysis) do
    analysis.alerts
    |> Enum.filter(&(&1["level"] == "high"))
    |> Enum.each(fn alert ->
      # Notifier les élus, CSE, direction
      notify_stakeholders(analysis.project_id, alert)

      # Créer une tâche Oban pour suivi
      create_follow_up_task(alert)

      # Mettre à jour le DUERP si nécessaire
      maybe_update_duerp(analysis.organization_id, alert)
    end)

    {:ok, length(Enum.filter(analysis.alerts, &(&1["level"] == "high")))}
  end

  defp notify_stakeholders(project_id, alert) do
    project = Roda.Projects.get!(project_id, preload: [:organization])

    # Email aux élus du CSE
    project.organization.cse_members
    |> Enum.each(fn member ->
      RodaWeb.Emails.send_alert_email(member, %{
        subject: "⚠️ Alerte QVCT : #{alert["theme"]}",
        alert: alert,
        project: project
      })
    end)

    # Notification in-app (Phoenix PubSub)
    RodaWeb.Endpoint.broadcast(
      "project:#{project_id}",
      "new_alert",
      %{alert: alert}
    )

    # SMS pour alertes critiques
    if alert["level"] == "high" do
      send_sms_alert(project.emergency_contacts, alert)
    end
  end

  defp create_follow_up_task(alert) do
    # Créer un rappel pour vérifier l'action corrective
    %{
      alert: alert,
      deadline: Date.add(Date.utc_today(), 7)
    }
    |> Roda.Workers.AlertFollowUpWorker.new(scheduled_at: DateTime.add(DateTime.utc_now(), 7, :day))
    |> Oban.insert()
  end

  defp maybe_update_duerp(organization_id, alert) do
    # Si risque psychosocial majeur, mise à jour obligatoire du DUERP
    if alert["level"] == "high" do
      Roda.Compliance.update_duerp(organization_id, %{
        type: "risque_psychosocial",
        source: "analyse_temoignages",
        description: alert["description"],
        theme: alert["theme"],
        date: Date.utc_today()
      })
    end
  end
end
```

### Worker de suivi

```elixir
defmodule Roda.Workers.AlertFollowUpWorker do
  use Oban.Worker, queue: :alerts

  @impl Oban.Worker
  def perform(%Oban.Job{args: %{"alert" => alert, "deadline" => deadline}}) do
    # Vérifier si une action a été prise
    action_taken = Roda.Actions.exists_for_alert?(alert)

    unless action_taken do
      # Relancer les responsables
      send_reminder_notification(alert)
    end

    :ok
  end
end
```

---

## 3. Méta-analyses (trimestriel, annuel)

### Description
Agréger plusieurs analyses mensuelles pour identifier les tendances long terme.

### Importance: ⭐⭐⭐⭐⭐ | Complexité: ⭐⭐⭐

### Implémentation

```elixir
defmodule Roda.Analyses.QuarterlyAnalyzer do
  @doc """
  Aggregates 3 monthly analyses into a quarterly meta-analysis.

  ## Example

      iex> QuarterlyAnalyzer.generate_quarterly_analysis(project_id, 1, 2025)
      {:ok, %QuarterlyAnalysis{}}
  """
  def generate_quarterly_analysis(project_id, quarter, year) do
    # Récupérer les 3 analyses mensuelles
    monthly_analyses = Roda.Analyses.list_for_quarter(project_id, quarter, year)

    # Construire le prompt avec les données structurées
    prompt = """
    Analysez l'évolution sur le trimestre Q#{quarter} #{year}.

    ## Données structurées des 3 mois

    ### Mois 1 (#{format_month(Enum.at(monthly_analyses, 0))})
    - Thèmes : #{format_themes(Enum.at(monthly_analyses, 0).themes)}
    - Alertes : #{format_alerts(Enum.at(monthly_analyses, 0).alerts)}
    - Résumé : #{Enum.at(monthly_analyses, 0).summary}

    ### Mois 2 (#{format_month(Enum.at(monthly_analyses, 1))})
    - Thèmes : #{format_themes(Enum.at(monthly_analyses, 1).themes)}
    - Alertes : #{format_alerts(Enum.at(monthly_analyses, 1).alerts)}
    - Résumé : #{Enum.at(monthly_analyses, 1).summary}

    ### Mois 3 (#{format_month(Enum.at(monthly_analyses, 2))})
    - Thèmes : #{format_themes(Enum.at(monthly_analyses, 2).themes)}
    - Alertes : #{format_alerts(Enum.at(monthly_analyses, 2).alerts)}
    - Résumé : #{Enum.at(monthly_analyses, 2).summary}

    ## Top citations du trimestre
    #{extract_top_citations(monthly_analyses)}

    ## Analyse attendue

    1. **Tendances sur 3 mois** : Utilisez les données d'intensité pour détecter les progressions/régressions
    2. **Thèmes critiques** nécessitant action immédiate
    3. **Recommandations priorisées** par urgence

    Format : narrative + JSON structuré
    """

    # Analyse + structuration
    {:ok, %{narrative: narrative, structured: data}} =
      Roda.Questions.Analyse.analyze_with_structure(prompt)

    # Stocker l'analyse trimestrielle
    Roda.Analyses.create_quarterly_analysis(%{
      project_id: project_id,
      quarter: quarter,
      year: year,
      narrative: narrative,
      trends: data["trends"],
      critical_themes: data["critical_themes"],
      recommendations: data["recommendations"],
      monthly_analyses_ids: Enum.map(monthly_analyses, & &1.id)
    })
  end

  defp format_themes(themes) do
    themes
    |> Enum.map(fn t ->
      "#{t["name"]} (intensité: #{t["period_2"]["intensity"]}, évolution: #{t["evolution"]["trend"]})"
    end)
    |> Enum.join(", ")
  end

  defp format_alerts(alerts) do
    alerts
    |> Enum.map(fn a -> "#{a["level"]}: #{a["theme"]}" end)
    |> Enum.join(", ")
  end

  defp extract_top_citations(monthly_analyses) do
    monthly_analyses
    |> Enum.flat_map(fn a ->
      Enum.flat_map(a.themes, & &1["key_citations"] || [])
    end)
    |> Enum.take(10)
    |> Enum.with_index(1)
    |> Enum.map(fn {citation, i} -> "#{i}. \"#{citation}\"" end)
    |> Enum.join("\n")
  end
end
```

---

## 4. Comparaisons inter-projets (benchmarking)

### Description
Comparer les indicateurs QVCT entre différents projets ou organisations.

### Importance: ⭐⭐⭐⭐ | Complexité: ⭐⭐⭐

### Implémentation

```elixir
defmodule Roda.Analyses.Benchmark do
  @doc """
  Compares QVCT metrics across multiple projects/organizations.

  ## Example

      iex> Benchmark.compare_projects([1, 2, 3], ~D[2025-01-01])
      [%{project_id: 1, risk_level: "high", ...}, ...]
  """
  def compare_projects(project_ids, period) do
    project_ids
    |> Enum.map(fn project_id ->
      analysis = Roda.Analyses.get_for_period(project_id, period)

      %{
        project_id: project_id,
        project_name: get_project_name(project_id),
        average_intensity: calculate_avg_intensity(analysis.themes),
        high_alerts_count: count_high_alerts(analysis.alerts),
        themes_degrading: count_degrading_themes(analysis.themes),
        sentiment_score: calculate_sentiment_score(analysis.themes),
        testimonies_count: analysis.testimonies_count
      }
    end)
    |> add_risk_level()
    |> Enum.sort_by(& &1.risk_level, :desc)
  end

  defp calculate_avg_intensity(themes) do
    themes
    |> Enum.map(& &1["period_2"]["intensity"])
    |> Enum.sum()
    |> Kernel./(length(themes))
    |> Float.round(1)
  end

  defp count_high_alerts(alerts) do
    Enum.count(alerts, &(&1["level"] == "high"))
  end

  defp count_degrading_themes(themes) do
    Enum.count(themes, &(&1["evolution"]["trend"] == "dégradation"))
  end

  defp calculate_sentiment_score(themes) do
    positive = Enum.count(themes, &(&1["period_2"]["sentiment"] == "positif"))
    negative = Enum.count(themes, &(&1["period_2"]["sentiment"] == "négatif"))
    total = length(themes)

    ((positive - negative) / total * 100)
    |> Float.round(0)
    |> trunc()
  end

  defp add_risk_level(projects) do
    Enum.map(projects, fn project ->
      risk_score =
        (project.average_intensity * 10) +
        (project.high_alerts_count * 15) +
        (project.themes_degrading * 5) -
        (project.sentiment_score * 0.5)

      level = cond do
        risk_score >= 80 -> "critical"
        risk_score >= 60 -> "high"
        risk_score >= 40 -> "medium"
        true -> "low"
      end

      Map.put(project, :risk_level, level)
    end)
  end
end
```

### Template HEEx

```heex
<div class="container mx-auto p-6">
  <h1 class="text-3xl font-bold mb-6">{gettext("Comparaison des projets")}</h1>

  <div class="overflow-x-auto">
    <table class="table table-zebra w-full">
      <thead>
        <tr>
          <th>{gettext("Projet")}</th>
          <th>{gettext("Intensité moyenne")}</th>
          <th>{gettext("Alertes critiques")}</th>
          <th>{gettext("Thèmes en dégradation")}</th>
          <th>{gettext("Score sentiment")}</th>
          <th>{gettext("Témoignages")}</th>
          <th>{gettext("Niveau de risque")}</th>
        </tr>
      </thead>
      <tbody>
        <%= for project <- @benchmark_data do %>
          <tr>
            <td class="font-semibold"><%= project.project_name %></td>
            <td>
              <div class="flex items-center gap-2">
                <%= project.average_intensity %>
                <progress class="progress progress-error w-20"
                  value={project.average_intensity} max="10"></progress>
              </div>
            </td>
            <td>
              <span class="badge badge-error"><%= project.high_alerts_count %></span>
            </td>
            <td><%= project.themes_degrading %></td>
            <td>
              <span class={sentiment_class(project.sentiment_score)}>
                <%= project.sentiment_score %>%
              </span>
            </td>
            <td><%= project.testimonies_count %></td>
            <td>
              <.risk_indicator level={project.risk_level} />
            </td>
          </tr>
        <% end %>
      </tbody>
    </table>
  </div>
</div>
```

---

## 5. Export réglementaire (DUERP, rapport CSE)

### Description
Générer automatiquement les documents réglementaires requis (DUERP, rapports CSE).

### Importance: ⭐⭐⭐⭐ | Complexité: ⭐⭐⭐⭐

### Implémentation

```elixir
defmodule Roda.Analyses.Export do
  @doc """
  Exports analysis to regulatory formats (DUERP, CSE report).

  ## Example

      iex> Export.export_to_duerp(analysis)
      {:ok, "/tmp/duerp_2025_01.pdf"}
  """
  def export_to_duerp(analysis) do
    # Document Unique d'Évaluation des Risques Professionnels
    document = %{
      date: Date.utc_today(),
      organization: analysis.organization.name,
      periode_analyse: analysis.period,
      risques_psychosociaux:
        analysis.alerts
        |> Enum.filter(&(&1["level"] in ["medium", "high"]))
        |> Enum.map(fn alert ->
          %{
            danger: alert["theme"],
            description: alert["description"],
            gravite: map_level_to_gravite(alert["level"]),
            probabilite: "probable",
            mesures_prevention: extract_recommendations(analysis, alert["theme"]),
            responsable: "Direction",
            echeance: Date.add(Date.utc_today(), 30)
          }
        end),
      unites_travail: list_work_units(analysis.project_id),
      signature: %{
        employeur: analysis.organization.legal_representative,
        cse: get_cse_representative(analysis.organization_id),
        date: Date.utc_today()
      }
    }

    generate_pdf(document, template: :duerp)
  end

  def export_to_cse_report(analyses, period) do
    # Rapport pour le Comité Social et Économique
    document = %{
      periode: period,
      organisation: get_organization_name(analyses),
      synthese_generale: summarize_period(analyses),
      indicateurs: %{
        nombre_temoignages: sum_testimonies(analyses),
        alertes_critiques: count_critical_alerts(analyses),
        themes_recurrents: identify_recurring_themes(analyses),
        evolution_climat_social: calculate_climate_evolution(analyses)
      },
      analyse_detaillee: %{
        themes_prioritaires: extract_priority_themes(analyses),
        evolution_par_theme: build_theme_evolution(analyses),
        zones_vigilance: identify_risk_zones(analyses)
      },
      actions_realisees: list_actions(period),
      actions_prevues: extract_all_recommendations(analyses),
      annexes: %{
        methodologie: "Analyse LLM des témoignages collectés",
        citations_representatives: extract_key_citations(analyses),
        graphiques: generate_charts_for_export(analyses)
      }
    }

    generate_docx(document, template: :cse_report)
  end

  defp map_level_to_gravite("high"), do: 3
  defp map_level_to_gravite("medium"), do: 2
  defp map_level_to_gravite("low"), do: 1

  defp extract_recommendations(analysis, theme) do
    analysis.recommendations["immediate"]
    |> Enum.filter(&String.contains?(&1, theme))
  end

  defp generate_pdf(data, opts) do
    # Utiliser une lib comme PdfGenerator ou ChromicPDF
    html = render_template(opts[:template], data)

    PdfGenerator.generate(html, page_size: "A4")
  end

  defp generate_docx(data, opts) do
    # Utiliser Docx ou export via LibreOffice
    {:ok, path} = Docx.generate(data, opts[:template])
    {:ok, path}
  end
end
```

---

## 6. KPI et métriques de suivi

### Description
Calculer des indicateurs clés de performance QVCT pour piloter l'organisation.

### Importance: ⭐⭐⭐⭐⭐ | Complexité: ⭐⭐

### Implémentation

```elixir
defmodule Roda.Analyses.Metrics do
  @doc """
  Calculates QVCT KPIs from structured analyses.

  ## Example

      iex> Metrics.calculate_kpis(project_id, ~D[2025-01-01]..~D[2025-12-31])
      %{rps_index: 67, degradation_rate: 42, ...}
  """
  def calculate_kpis(project_id, period) do
    analyses = Roda.Analyses.list_for_period(project_id, period)

    %{
      # Indice de risque psychosocial (0-100)
      rps_index: calculate_rps_index(analyses),

      # Taux de dégradation (% de thèmes en dégradation)
      degradation_rate: calculate_degradation_rate(analyses),

      # Score de réactivité (temps moyen de réponse aux alertes)
      reactivity_score: calculate_reactivity_score(analyses),

      # Tendance générale (amélioration/dégradation)
      overall_trend: determine_trend(analyses),

      # Nombre de thèmes critiques
      critical_themes_count: count_critical_themes(analyses),

      # Score d'engagement (participation aux témoignages)
      engagement_score: calculate_engagement(analyses),

      # Taux de résolution (% d'alertes suivies d'actions)
      resolution_rate: calculate_resolution_rate(analyses)
    }
  end

  defp calculate_rps_index(analyses) do
    # Formule : moyenne pondérée des intensités + pénalité alertes
    intensities =
      analyses
      |> Enum.flat_map(& &1.themes)
      |> Enum.map(& &1["period_2"]["intensity"])
      |> Enum.map(&(&1 * 10))  # Ramener à 0-100

    alerts_penalty =
      analyses
      |> Enum.flat_map(& &1.alerts)
      |> Enum.map(fn
        %{"level" => "high"} -> 15
        %{"level" => "medium"} -> 5
        _ -> 0
      end)
      |> Enum.sum()

    base_score = if length(intensities) > 0 do
      Enum.sum(intensities) / length(intensities)
    else
      0
    end

    (base_score + alerts_penalty)
    |> min(100)
    |> round()
  end

  defp calculate_degradation_rate(analyses) do
    all_themes = Enum.flat_map(analyses, & &1.themes)
    degrading = Enum.count(all_themes, &(&1["evolution"]["trend"] == "dégradation"))

    if length(all_themes) > 0 do
      (degrading / length(all_themes) * 100) |> round()
    else
      0
    end
  end

  defp calculate_reactivity_score(analyses) do
    # Analyser le temps entre alerte et action corrective
    alerts_with_actions =
      analyses
      |> Enum.flat_map(& &1.alerts)
      |> Enum.map(fn alert ->
        action = Roda.Actions.get_for_alert(alert)
        if action do
          Date.diff(action.created_at, alert.detected_at)
        else
          nil
        end
      end)
      |> Enum.reject(&is_nil/1)

    if length(alerts_with_actions) > 0 do
      avg_days = Enum.sum(alerts_with_actions) / length(alerts_with_actions)
      # Score inversé : moins de jours = meilleur score
      max(0, 100 - avg_days * 3) |> round()
    else
      50  # Score neutre si pas de données
    end
  end

  defp determine_trend(analyses) do
    # Comparer première et dernière période
    if length(analyses) < 2 do
      "insufficient_data"
    else
      first_score = calculate_rps_index([List.first(analyses)])
      last_score = calculate_rps_index([List.last(analyses)])

      cond do
        last_score < first_score - 10 -> "amélioration"
        last_score > first_score + 10 -> "dégradation"
        true -> "stable"
      end
    end
  end

  defp count_critical_themes(analyses) do
    analyses
    |> Enum.flat_map(& &1.themes)
    |> Enum.count(fn theme ->
      theme["period_2"]["intensity"] >= 8 and
      theme["evolution"]["trend"] == "dégradation"
    end)
  end

  defp calculate_engagement(analyses) do
    # Basé sur le nombre de témoignages / employés
    total_testimonies = Enum.sum(Enum.map(analyses, & &1.testimonies_count))
    employee_count = get_employee_count(List.first(analyses).project_id)

    if employee_count > 0 do
      min(100, (total_testimonies / employee_count * 100) |> round())
    else
      0
    end
  end

  defp calculate_resolution_rate(analyses) do
    all_alerts = Enum.flat_map(analyses, & &1.alerts)
    resolved = Enum.count(all_alerts, fn alert ->
      Roda.Actions.exists_for_alert?(alert)
    end)

    if length(all_alerts) > 0 do
      (resolved / length(all_alerts) * 100) |> round()
    else
      100  # Pas d'alertes = 100% résolu
    end
  end
end
```

### Dashboard KPI

```heex
<div class="container mx-auto p-6">
  <h1 class="text-3xl font-bold mb-6">{gettext("KPI QVCT")}</h1>

  <div class="grid grid-cols-3 gap-6 mb-8">
    <.stat_card
      title={gettext("Indice RPS")}
      value={@kpis.rps_index}
      max={100}
      trend={@kpis.overall_trend}
      alert_if={@kpis.rps_index > 70}
      description={gettext("Risque psychosocial global")} />

    <.stat_card
      title={gettext("Taux de dégradation")}
      value={"#{@kpis.degradation_rate}%"}
      trend={trend_from_previous(@kpis.degradation_rate, @previous_kpis.degradation_rate)}
      alert_if={@kpis.degradation_rate > 50}
      description={gettext("Thèmes en détérioration")} />

    <.stat_card
      title={gettext("Thèmes critiques")}
      value={@kpis.critical_themes_count}
      alert_if={@kpis.critical_themes_count > 3}
      description={gettext("Nécessitent action immédiate")} />
  </div>

  <div class="grid grid-cols-3 gap-6">
    <.stat_card
      title={gettext("Réactivité")}
      value={"#{@kpis.reactivity_score}/100"}
      trend={if @kpis.reactivity_score > 70, do: "up", else: "down"}
      description={gettext("Temps de réponse aux alertes")} />

    <.stat_card
      title={gettext("Engagement")}
      value={"#{@kpis.engagement_score}%"}
      trend={trend_from_previous(@kpis.engagement_score, @previous_kpis.engagement_score)}
      description={gettext("Taux de participation")} />

    <.stat_card
      title={gettext("Taux de résolution")}
      value={"#{@kpis.resolution_rate}%"}
      alert_if={@kpis.resolution_rate < 70}
      description={gettext("Alertes avec actions")} />
  </div>
</div>
```

---

## 7. Filtrage et recherche avancée

### Description
Permettre aux utilisateurs de filtrer et rechercher dans les analyses historiques.

### Importance: ⭐⭐⭐⭐ | Complexité: ⭐⭐

### Implémentation

```elixir
defmodule Roda.Analyses do
  @doc """
  Searches analyses with advanced filters.

  ## Example

      iex> Analyses.search(%{theme: "Autonomie", alert_level: "high"})
      [%MonthlyAnalysis{}, ...]
  """
  def search(filters) do
    from(a in MonthlyAnalysis,
      where: a.project_id == ^filters.project_id
    )
    |> filter_by_theme(filters[:theme])
    |> filter_by_alert_level(filters[:alert_level])
    |> filter_by_evolution(filters[:evolution])
    |> filter_by_date_range(filters[:date_from], filters[:date_to])
    |> filter_by_intensity(filters[:min_intensity])
    |> Repo.all()
  end

  defp filter_by_theme(query, nil), do: query
  defp filter_by_theme(query, theme) do
    from(a in query,
      where: fragment("? @> ?", a.themes, ^[%{name: theme}])
    )
  end

  defp filter_by_alert_level(query, nil), do: query
  defp filter_by_alert_level(query, level) do
    from(a in query,
      where: fragment("? @> ?", a.alerts, ^[%{level: level}])
    )
  end

  defp filter_by_evolution(query, nil), do: query
  defp filter_by_evolution(query, evolution) do
    from(a in query,
      where: fragment(
        "EXISTS (SELECT 1 FROM jsonb_array_elements(?) AS theme WHERE theme->'evolution'->>'trend' = ?)",
        a.themes,
        ^evolution
      )
    )
  end

  defp filter_by_date_range(query, nil, nil), do: query
  defp filter_by_date_range(query, from, to) do
    query
    |> maybe_filter_from(from)
    |> maybe_filter_to(to)
  end

  defp maybe_filter_from(query, nil), do: query
  defp maybe_filter_from(query, from) do
    from(a in query, where: a.period >= ^from)
  end

  defp maybe_filter_to(query, nil), do: query
  defp maybe_filter_to(query, to) do
    from(a in query, where: a.period <= ^to)
  end

  defp filter_by_intensity(query, nil), do: query
  defp filter_by_intensity(query, min_intensity) do
    from(a in query,
      where: fragment(
        "EXISTS (SELECT 1 FROM jsonb_array_elements(?) AS theme WHERE (theme->'period_2'->>'intensity')::int >= ?)",
        a.themes,
        ^min_intensity
      )
    )
  end
end
```

### Interface de recherche

```heex
<div class="container mx-auto p-6">
  <h1 class="text-3xl font-bold mb-6">{gettext("Recherche d'analyses")}</h1>

  <.form for={@search_form} phx-submit="search" class="bg-base-200 p-6 rounded-lg mb-6">
    <div class="grid grid-cols-3 gap-4 mb-4">
      <.input
        type="select"
        field={@search_form[:theme]}
        label={gettext("Thème")}
        options={@available_themes}
        prompt={gettext("Tous les thèmes")} />

      <.input
        type="select"
        field={@search_form[:evolution]}
        label={gettext("Évolution")}
        options={[
          {gettext("Dégradation"), "dégradation"},
          {gettext("Amélioration"), "amélioration"},
          {gettext("Stable"), "stable"},
          {gettext("Nouveau"), "nouveau"}
        ]}
        prompt={gettext("Toutes évolutions")} />

      <.input
        type="select"
        field={@search_form[:alert_level]}
        label={gettext("Niveau d'alerte")}
        options={[
          {gettext("Critique"), "high"},
          {gettext("Moyen"), "medium"},
          {gettext("Faible"), "low"}
        ]}
        prompt={gettext("Tous niveaux")} />
    </div>

    <div class="grid grid-cols-3 gap-4 mb-4">
      <.input
        type="date"
        field={@search_form[:date_from]}
        label={gettext("Date de début")} />

      <.input
        type="date"
        field={@search_form[:date_to]}
        label={gettext("Date de fin")} />

      <.input
        type="number"
        field={@search_form[:min_intensity]}
        label={gettext("Intensité minimale")}
        min="1" max="10" />
    </div>

    <div class="flex gap-2">
      <button type="submit" class="btn btn-primary">
        {gettext("Rechercher")}
      </button>
      <button type="button" phx-click="reset_search" class="btn btn-ghost">
        {gettext("Réinitialiser")}
      </button>
    </div>
  </.form>

  <!-- Résultats -->
  <div class="space-y-4">
    <%= for analysis <- @search_results do %>
      <.card>
        <div class="flex justify-between items-start">
          <div>
            <h3 class="text-lg font-semibold">
              <%= Calendar.strftime(analysis.period, "%B %Y") %>
            </h3>
            <p class="text-sm text-gray-600"><%= analysis.summary %></p>

            <div class="flex gap-2 mt-2">
              <%= for theme <- Enum.take(analysis.themes, 3) do %>
                <span class="badge badge-outline">
                  <%= theme["name"] %>
                </span>
              <% end %>
            </div>
          </div>

          <div class="flex flex-col items-end gap-2">
            <%= for alert <- Enum.filter(analysis.alerts, &(&1["level"] == "high")) do %>
              <span class="badge badge-error">
                <%= alert["theme"] %>
              </span>
            <% end %>

            <.link navigate={~p"/analyses/#{analysis.id}"} class="btn btn-sm btn-primary">
              {gettext("Voir détails")}
            </.link>
          </div>
        </div>
      </.card>
    <% end %>
  </div>
</div>
```

---

## 8. API pour outils externes (SIRH, BI)

### Description
Exposer les données via API REST/GraphQL pour intégration avec d'autres systèmes (SIRH, Business Intelligence, etc.).

### Importance: ⭐⭐⭐ | Complexité: ⭐⭐

### Implémentation

```elixir
defmodule RodaWeb.API.AnalysesController do
  use RodaWeb, :controller

  @doc """
  Returns structured analysis data for external tools integration.

  ## Example

      GET /api/analyses/123
      Authorization: Bearer <token>
  """
  def show(conn, %{"id" => id}) do
    with {:ok, analysis} <- Roda.Analyses.get(id),
         :ok <- authorize_access(conn, analysis) do

      json(conn, %{
        data: %{
          id: analysis.id,
          period: analysis.period,
          summary: analysis.summary,
          themes: analysis.themes,
          alerts: analysis.alerts,
          recommendations: analysis.recommendations,
          kpis: Roda.Analyses.Metrics.calculate_kpis_for_analysis(analysis),
          metadata: %{
            testimonies_count: analysis.testimonies_count,
            analyzed_at: analysis.inserted_at,
            project_id: analysis.project_id
          }
        }
      })
    else
      {:error, :not_found} ->
        send_resp(conn, 404, "Analysis not found")
      {:error, :unauthorized} ->
        send_resp(conn, 403, "Unauthorized")
    end
  end

  def index(conn, params) do
    with {:ok, project_id} <- validate_project_access(conn, params["project_id"]) do
      analyses =
        Roda.Analyses.list_monthly_analyses(project_id,
          from: params["from"],
          to: params["to"],
          theme: params["theme"]
        )

      json(conn, %{
        data: Enum.map(analyses, &serialize_analysis/1),
        meta: %{
          total: length(analyses),
          aggregated_kpis: calculate_aggregated_kpis(analyses),
          period: %{
            from: params["from"],
            to: params["to"]
          }
        }
      })
    end
  end

  defp serialize_analysis(analysis) do
    %{
      id: analysis.id,
      period: analysis.period,
      summary: analysis.summary,
      themes_count: length(analysis.themes),
      high_alerts_count: Enum.count(analysis.alerts, &(&1["level"] == "high")),
      rps_index: calculate_rps_for_analysis(analysis)
    }
  end
end
```

---

## 9. Prédiction de risques (ML simple)

### Description
Utiliser l'historique des analyses pour prédire les risques futurs.

### Importance: ⭐⭐⭐ | Complexité: ⭐⭐⭐⭐

### Implémentation

```elixir
defmodule Roda.Analyses.Prediction do
  @doc """
  Predicts risk level for next period based on historical trends.

  ## Example

      iex> Prediction.predict_next_month_risk(project_id)
      %{predicted_rps_index: 72, confidence: 0.85, recommendation: "..."}
  """
  def predict_next_month_risk(project_id) do
    # Récupérer les 6 derniers mois
    analyses = Roda.Analyses.list_monthly_analyses(project_id, last: 6)

    if length(analyses) < 3 do
      {:error, :insufficient_data}
    else
      # Extraire features
      features = extract_features(analyses)

      # Régression linéaire simple
      trend = calculate_linear_trend(features)

      {:ok, %{
        predicted_rps_index: round(trend.next_value),
        confidence: trend.r_squared,
        trend_direction: trend.slope > 0 && "increasing" || "decreasing",
        recommendation: generate_recommendation(trend.next_value),
        risk_themes: identify_high_risk_themes(analyses)
      }}
    end
  end

  defp extract_features(analyses) do
    Enum.map(analyses, fn a ->
      %{
        rps_index: Roda.Analyses.Metrics.calculate_rps_index([a]),
        avg_intensity: calculate_avg_intensity(a.themes),
        high_alerts: Enum.count(a.alerts, &(&1["level"] == "high")),
        degrading_themes: Enum.count(a.themes, &(&1["evolution"]["trend"] == "dégradation"))
      }
    end)
  end

  defp calculate_linear_trend(features) do
    # Extraire série temporelle du RPS index
    values = Enum.map(features, & &1.rps_index)
    n = length(values)
    x = Enum.to_list(1..n)

    # Calcul régression linéaire
    x_mean = Enum.sum(x) / n
    y_mean = Enum.sum(values) / n

    numerator =
      Enum.zip(x, values)
      |> Enum.map(fn {xi, yi} -> (xi - x_mean) * (yi - y_mean) end)
      |> Enum.sum()

    denominator =
      x
      |> Enum.map(fn xi -> :math.pow(xi - x_mean, 2) end)
      |> Enum.sum()

    slope = numerator / denominator
    intercept = y_mean - slope * x_mean

    # Prédiction pour période n+1
    next_value = slope * (n + 1) + intercept

    # Calcul R²
    predictions = Enum.map(x, fn xi -> slope * xi + intercept end)
    ss_res =
      Enum.zip(values, predictions)
      |> Enum.map(fn {y, pred} -> :math.pow(y - pred, 2) end)
      |> Enum.sum()

    ss_tot =
      values
      |> Enum.map(fn y -> :math.pow(y - y_mean, 2) end)
      |> Enum.sum()

    r_squared = 1 - (ss_res / ss_tot)

    %{
      slope: slope,
      next_value: next_value,
      r_squared: r_squared
    }
  end

  defp generate_recommendation(predicted_rps) do
    cond do
      predicted_rps >= 80 ->
        "Action urgente requise : risque psychosocial critique prévu"
      predicted_rps >= 70 ->
        "Action préventive fortement recommandée"
      predicted_rps >= 60 ->
        "Surveillance renforcée conseillée"
      true ->
        "Poursuite de la surveillance habituelle"
    end
  end

  defp identify_high_risk_themes(analyses) do
    # Identifier les thèmes avec tendance à la hausse constante
    analyses
    |> Enum.flat_map(& &1.themes)
    |> Enum.group_by(& &1["name"])
    |> Enum.map(fn {theme_name, theme_data} ->
      intensities = Enum.map(theme_data, & &1["period_2"]["intensity"])
      trend = if length(intensities) >= 2 do
        List.last(intensities) - List.first(intensities)
      else
        0
      end

      {theme_name, trend}
    end)
    |> Enum.filter(fn {_name, trend} -> trend > 1 end)
    |> Enum.sort_by(fn {_name, trend} -> trend end, :desc)
    |> Enum.take(3)
    |> Enum.map(fn {name, _trend} -> name end)
  end
end
```

---

## Tableau récapitulatif

| Cas d'usage | Importance | Complexité | Impact utilisateur | Priorité |
|-------------|------------|------------|-------------------|----------|
| **Dashboards visuels** | ⭐⭐⭐⭐⭐ | ⭐⭐⭐ | Très élevé | 1 |
| **Alertes automatiques** | ⭐⭐⭐⭐⭐ | ⭐⭐ | Très élevé | 1 |
| **KPI tracking** | ⭐⭐⭐⭐⭐ | ⭐⭐ | Élevé | 1 |
| **Méta-analyses** | ⭐⭐⭐⭐⭐ | ⭐⭐⭐ | Élevé | 2 |
| **Recherche/filtrage** | ⭐⭐⭐⭐ | ⭐⭐ | Moyen | 2 |
| **Export réglementaire** | ⭐⭐⭐⭐ | ⭐⭐⭐⭐ | Élevé | 2 |
| **Comparaisons inter-projets** | ⭐⭐⭐⭐ | ⭐⭐⭐ | Moyen | 3 |
| **API externe** | ⭐⭐⭐ | ⭐⭐ | Faible | 3 |
| **Prédiction** | ⭐⭐⭐ | ⭐⭐⭐⭐ | Moyen | 4 |

---

## Recommandation d'implémentation

### Phase 1 (MVP - 2-3 semaines)
1. **KPI tracking** - Impact immédiat
2. **Alertes automatiques** - Valeur QVCT directe
3. **Dashboard simple** - Visualisation de base

### Phase 2 (Consolidation - 3-4 semaines)
4. **Méta-analyses trimestrielles**
5. **Recherche et filtrage**
6. **Export DUERP** (obligation légale)

### Phase 3 (Avancé - 4-6 semaines)
7. **Dashboards avancés** avec graphiques interactifs
8. **Comparaisons inter-projets**
9. **API externe**

### Phase 4 (Innovation - optionnel)
10. **Prédiction ML**
11. **Intégration SIRH**
12. **Rapports automatisés CSE**
