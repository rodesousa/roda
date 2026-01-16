import { createGrid, GridApi, GridOptions, ColDef, ModuleRegistry, AllCommunityModule, getGridApi } from "ag-grid-community"
import "ag-grid-community/styles/ag-grid.css"
import "ag-grid-community/styles/ag-theme-alpine.css"

ModuleRegistry.registerModules([AllCommunityModule])

const AgGridHook = {
  gridApi: null as GridApi | null,

  mounted(this: typeof AgGridHook) {
    const self = this

    const columnDefs: ColDef[] = JSON.parse(
      this.el.dataset.columnDefs || "[]"
    )

    const rowData: any[] = JSON.parse(
      this.el.dataset.rows || "[]"
    )

    const gridOptions: GridOptions = {
      columnDefs,
      rowData,
      pagination: true,
      paginationPageSize: 20,
      defaultColDef: {
        sortable: true,
        filter: true,
        resizable: true,
      },
    }

    this.gridApi = createGrid(this.el, gridOptions)

    // Send filtered IDs automatically when filter changes
    this.gridApi.addEventListener('filterChanged', () => {
      this.sendFilteredIds()
    })

    // Send initial IDs after grid is ready to synchronize with server
    this.sendFilteredIds()

    this.handleEvent("get_filtered_ids", () => {
      this.sendFilteredIds()
    })

    this.handleEvent("grid:set-filter", ({ field, value }) => {
      if (!this.gridApi) return
      this.gridApi.setColumnFilterModel(field, {
        filterType: 'text',
        type: 'startsWith',
        filter: value,
      })
      this.gridApi.onFilterChanged()
    })

    this.handleEvent("grid:clear-filter", ({ field }) => {
      if (!this.gridApi) return
      this.gridApi.setColumnFilterModel(field, null)
      this.gridApi.onFilterChanged()
    })

    this.handleEvent("update-grid", ({ rows }) => {
      if (!this.gridApi) return
      this.gridApi.setGridOption('rowData', rows)
    })

    window.addEventListener("map-selected", (event) => {
      this.gridApi.setColumnFilterModel(event.detail.filter, {
        filterType: 'text',
        type: 'startsWith',
        filter: event.detail.name,
      })
      this.gridApi.setColumnFilterModel(event.detail.reset, null);
      this.gridApi.onFilterChanged();
    })
  },

  sendFilteredIds() {
    if (!this.gridApi) return

    const filteredIds: string[] = []
    this.gridApi.forEachNodeAfterFilter((node) => {
      if (node.data && node.data.id) {
        filteredIds.push(node.data.id)
      }
    })

    this.pushEvent("filtered_ids", { ids: filteredIds, count: filteredIds.length })
  },

  updated() {
    const newRows = JSON.parse(this.el.dataset.rows || "[]")
    if (this.gridApi) {
      this.gridApi.setGridOption('rowData', newRows)
    }
  },

  destroyed() {
    if (this.gridApi) {
      this.gridApi.destroy()
    }
  },

}

export default AgGridHook
