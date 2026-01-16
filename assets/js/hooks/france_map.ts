import * as d3 from "d3"
import type { Selection, ZoomBehavior, GeoPath, GeoProjection } from "d3"
import type { Feature, FeatureCollection, Geometry } from "geojson"

// =============================================================================
// Types
// =============================================================================

interface GeoProperties {
  nom: string
  code: string
}

type GeoFeature = Feature<Geometry, GeoProperties>
type GeoData = FeatureCollection<Geometry, GeoProperties>

interface Entry {
  department?: string
  region?: string
  [key: string]: unknown
}

interface MapDataEvent {
  entries: Entry[]
}

interface ChangeViewEvent {
  view: ViewType
  entries: Entry[]
}

type ViewType = "department" | "region"

type SvgSelection = Selection<SVGSVGElement, unknown, null, undefined>
type GroupSelection = Selection<SVGGElement, unknown, null, undefined>
type TooltipSelection = Selection<HTMLDivElement, unknown, null, undefined>
type ControlsSelection = Selection<HTMLDivElement, unknown, null, undefined>

interface LiveViewHook {
  el: HTMLElement & { dataset: DOMStringMap }
  pushEvent: (event: string, payload: object) => void
  handleEvent: <T>(event: string, callback: (payload: T) => void) => void
}

// =============================================================================
// Helper Functions (pure, testables)
// =============================================================================

function normalize(name: string | undefined): string {
  if (!name) return ""
  return name
    .trim()
    .toLowerCase()
    .normalize("NFD")
    .replace(/[\u0300-\u036f]/g, "")
    .replace(/[-']/g, " ")
    .replace(/\s+/g, " ")
}

function countByField(entries: Entry[], field: "department" | "region"): Map<string, number> {
  const counts = new Map<string, number>()

  for (const entry of entries) {
    const value = entry[field]
    if (typeof value === "string") {
      const key = normalize(value)
      counts.set(key, (counts.get(key) || 0) + 1)
    }
  }

  return counts
}

function createColorScale(maxCount: number): d3.ScaleSequential<string> {
  return d3.scaleSequential<string>()
    .domain([0, maxCount])
    .interpolator(d3.interpolateBlues)
}

function createProjection(view: ViewType, width: number, height: number): GeoProjection {
  const scale = view === "region" ? 2600 : 2800

  return d3.geoConicConformal()
    .center([2.454071, 46.279229])
    .scale(scale)
    .translate([width / 2, height / 2])
}

// =============================================================================
// Main Hook
// =============================================================================

const FranceMap = {
  // State
  svg: null as SvgSelection | null,
  mapGroup: null as GroupSelection | null,
  tooltip: null as TooltipSelection | null,
  zoomControls: null as ControlsSelection | null,
  zoom: null as ZoomBehavior<SVGSVGElement, unknown> | null,
  geoData: null as { department: GeoData; region: GeoData } | null,
  currentView: "department" as ViewType,
  width: 800,
  height: 600,

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  async mounted(this: typeof FranceMap & LiveViewHook) {
    const entries: Entry[] = JSON.parse(this.el.dataset.entries || "[]")
    this.currentView = (this.el.dataset.view as ViewType) || "department"

    await this.loadGeoData()
    this.initializeSvg()
    this.initializeZoom()
    this.initializeZoomControls()
    this.initializeTooltip()
    this.renderMap(entries)
    this.bindLiveViewEvents()
  },

  destroyed(this: typeof FranceMap) {
    this.tooltip?.remove()
    this.zoomControls?.remove()
  },

  // ---------------------------------------------------------------------------
  // Initialization
  // ---------------------------------------------------------------------------

  async loadGeoData(this: typeof FranceMap) {
    const [departments, regions] = await Promise.all([
      d3.json<GeoData>("/geo/departements.json"),
      d3.json<GeoData>("/geo/regions.json")
    ])

    if (!departments || !regions) {
      throw new Error("Failed to load GeoJSON data")
    }

    this.geoData = { department: departments, region: regions }
  },

  initializeSvg(this: typeof FranceMap) {
    const rect = this.el.getBoundingClientRect()
    this.width = rect.width || 800
    this.height = rect.height || 600

    this.svg = d3.select(this.el)
      .append("svg")
      .attr("viewBox", `0 0 ${this.width} ${this.height}`)
      .style("width", "100%")
      .style("height", "100%")
      .style("cursor", "grab")

    this.mapGroup = this.svg.append("g").attr("class", "map-paths")
  },

  initializeZoom(this: typeof FranceMap) {
    if (!this.svg || !this.mapGroup) return

    const mapGroup = this.mapGroup
    const svg = this.svg

    this.zoom = d3.zoom<SVGSVGElement, unknown>()
      .scaleExtent([1, 8])
      .on("zoom", (event) => mapGroup.attr("transform", event.transform))
      .on("start", () => svg.style("cursor", "grabbing"))
      .on("end", () => svg.style("cursor", "grab"))

    this.svg.call(this.zoom)
    this.svg.on("dblclick.zoom", () => this.resetZoom())
  },

  initializeTooltip(this: typeof FranceMap) {
    this.tooltip = d3.select(this.el)
      .append("div")
      .attr("class", "map-tooltip")
      .style("position", "absolute")
      .style("visibility", "hidden")
      .style("background", "rgba(0,0,0,0.8)")
      .style("color", "white")
      .style("padding", "8px 12px")
      .style("border-radius", "4px")
      .style("font-size", "14px")
      .style("pointer-events", "none")
      .style("z-index", "1000")
  },

  initializeZoomControls(this: typeof FranceMap) {
    const controls = d3.select(this.el)
      .append("div")
      .attr("class", "zoom-controls")
      .style("position", "absolute")
      .style("top", "10px")
      .style("right", "10px")
      .style("display", "flex")
      .style("flex-direction", "column")
      .style("gap", "4px")
      .style("z-index", "1000")

    const buttonClass = "btn btn-sm btn-square btn-ghost bg-base-100 shadow"

    const icons = {
      zoomIn: '<svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M12 4v16m8-8H4" /></svg>',
      zoomOut: '<svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M20 12H4" /></svg>',
      reset: '<svg xmlns="http://www.w3.org/2000/svg" class="h-4 w-4" fill="none" viewBox="0 0 24 24" stroke="currentColor"><path stroke-linecap="round" stroke-linejoin="round" stroke-width="2" d="M4 8V4m0 0h4M4 4l5 5m11-1V4m0 0h-4m4 0l-5 5M4 16v4m0 0h4m-4 0l5-5m11 5l-5-5m5 5v-4m0 4h-4" /></svg>'
    }

    controls.append("button").attr("class", buttonClass).html(icons.zoomIn).on("click", () => this.zoomIn())
    controls.append("button").attr("class", buttonClass).html(icons.zoomOut).on("click", () => this.zoomOut())
    controls.append("button").attr("class", buttonClass).attr("title", "Reset zoom").html(icons.reset).on("click", () => this.resetZoom())

    this.zoomControls = controls
  },

  bindLiveViewEvents(this: typeof FranceMap & LiveViewHook) {
    this.handleEvent<ChangeViewEvent>("change-map-view", ({ view, entries }) => {
      this.currentView = view
      this.resetZoom()
      this.renderMap(entries)
    })

    this.handleEvent<MapDataEvent>("map-data", ({ entries }) => {
      this.renderMap(entries)
    })
  },

  // ---------------------------------------------------------------------------
  // Zoom Actions
  // ---------------------------------------------------------------------------

  zoomIn(this: typeof FranceMap) {
    this.svg?.transition().duration(300).call(this.zoom!.scaleBy, 1.5)
  },

  zoomOut(this: typeof FranceMap) {
    this.svg?.transition().duration(300).call(this.zoom!.scaleBy, 0.67)
  },

  resetZoom(this: typeof FranceMap) {
    this.svg?.transition().duration(300).call(this.zoom!.transform, d3.zoomIdentity)
  },

  // ---------------------------------------------------------------------------
  // Rendering
  // ---------------------------------------------------------------------------

  renderMap(this: typeof FranceMap & LiveViewHook, entries: Entry[]) {
    if (!this.geoData || !this.mapGroup) return

    const geo = this.geoData[this.currentView]
    const field = this.currentView === "region" ? "region" : "department"

    // Data preparation
    const counts = countByField(entries, field)
    const maxCount = Math.max(...counts.values(), 1)
    const colorScale = createColorScale(maxCount)
    const projection = createProjection(this.currentView, this.width, this.height)
    const pathGenerator = d3.geoPath().projection(projection)

    const getCount = (nom: string | undefined): number => counts.get(normalize(nom)) || 0
    const getFill = (feature: GeoFeature): string => {
      const count = getCount(feature.properties.nom)
      return count === 0 ? "#f0f0f0" : colorScale(count)
    }

    // D3 data join
    const paths = this.mapGroup
      .selectAll<SVGPathElement, GeoFeature>("path")
      .data(geo.features, (d) => d.properties.code)

    // Exit
    paths.exit()
      .transition()
      .duration(200)
      .style("opacity", 0)
      .remove()

    // Enter + Update
    const enterUpdate = paths.enter()
      .append("path")
      .style("opacity", 0)
      .merge(paths)

    enterUpdate
      .transition()
      .duration(300)
      .style("opacity", 1)
      .attr("d", (d) => pathGenerator(d) || "")
      .attr("stroke", "#333")
      .attr("stroke-width", 0.5)
      .attr("fill", getFill)
      .on("end", () => this.bindPathEvents(getCount))
  },

  bindPathEvents(this: typeof FranceMap & LiveViewHook, getCount: (nom: string | undefined) => number) {
    if (!this.mapGroup || !this.tooltip) return
    const currentView = this.currentView
    const tooltip = this.tooltip
    const el = this.el
    const pushEvent = this.pushEvent.bind(this)

    this.mapGroup
      .selectAll<SVGPathElement, GeoFeature>("path")
      .on("mouseover", function(_event, d) {
        const count = getCount(d.properties.nom)
        d3.select(this).attr("stroke-width", 2).attr("stroke", "#000")
        tooltip
          .style("visibility", "visible")
          .html(`<strong>${d.properties.nom}</strong><br/>${count} occurrence(s)`)
      })
      .on("mousemove", function(event) {
        const rect = el.getBoundingClientRect()
        tooltip
          .style("left", `${event.clientX - rect.left + 10}px`)
          .style("top", `${event.clientY - rect.top - 10}px`)
      })
      .on("mouseout", function() {
        d3.select(this).attr("stroke-width", 0.5).attr("stroke", "#333")
        tooltip.style("visibility", "hidden")
      })
      .on("click", function(_event, d) {
        const event = new CustomEvent("map-selected", {
          detail: { name: d.properties.nom, filter: currentView, reset: currentView === "region" ? "department" : "region" }
        })
        window.dispatchEvent(event)
        pushEvent("map:select", { name: d.properties.nom, type: currentView })
      })
  }
}

export default FranceMap
