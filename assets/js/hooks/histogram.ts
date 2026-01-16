import * as d3 from "d3"
import type { Selection } from "d3"

// =============================================================================
// Types
// =============================================================================

interface HistogramDataPoint {
  label: string
  count: number
}

type SvgSelection = Selection<SVGSVGElement, unknown, null, undefined>

interface LiveViewHook {
  el: HTMLElement & { dataset: DOMStringMap }
}

// =============================================================================
// Main Hook
// =============================================================================

export const Histogram = {
  // State
  svg: null as SvgSelection | null,

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  mounted(this: typeof Histogram & LiveViewHook) {
    this.renderChart()
  },

  updated(this: typeof Histogram & LiveViewHook) {
    this.renderChart()
  },

  // ---------------------------------------------------------------------------
  // Rendering
  // ---------------------------------------------------------------------------

  renderChart(this: typeof Histogram & LiveViewHook) {
    // Parse data from dataset
    const data: HistogramDataPoint[] = JSON.parse(this.el.dataset.values || "[]")

    if (data.length === 0) {
      return
    }

    // Clear previous SVG
    d3.select(this.el).selectAll("svg").remove()

    // Dimensions
    const container = this.el
    const width = container.clientWidth
    const height = data.length * 40
    const margin = { top: 10, right: 60, bottom: 10, left: 150 }

    // Create SVG
    this.svg = d3.select(container)
      .append("svg")
      .attr("width", width)
      .attr("height", height)

    // Scales
    const maxCount = d3.max(data, d => d.count) || 0

    const xScale = d3.scaleLinear()
      .domain([0, maxCount])
      .range([margin.left, width - margin.right])

    const yScale = d3.scaleBand()
      .domain(data.map(d => d.label))
      .range([margin.top, height - margin.bottom])
      .padding(0.2)

    // Bars
    this.svg.selectAll("rect")
      .data(data)
      .join("rect")
      .attr("x", margin.left)
      .attr("y", d => yScale(d.label) || 0)
      .attr("width", d => xScale(d.count) - margin.left)
      .attr("height", yScale.bandwidth())
      .attr("fill", "#6366f1")

    // Labels (left side)
    this.svg.selectAll(".label")
      .data(data)
      .join("text")
      .attr("class", "label")
      .attr("x", margin.left - 10)
      .attr("y", d => (yScale(d.label) || 0) + yScale.bandwidth() / 2)
      .attr("text-anchor", "end")
      .attr("dominant-baseline", "middle")
      .attr("fill", "#333")
      .attr("font-size", "12px")
      .text(d => d.label)

    // Count values (right side of bars)
    this.svg.selectAll(".count")
      .data(data)
      .join("text")
      .attr("class", "count")
      .attr("x", d => xScale(d.count) + 5)
      .attr("y", d => (yScale(d.label) || 0) + yScale.bandwidth() / 2)
      .attr("text-anchor", "start")
      .attr("dominant-baseline", "middle")
      .attr("fill", "#666")
      .attr("font-size", "12px")
      .attr("font-weight", "bold")
      .text(d => d.count)
  }
}
