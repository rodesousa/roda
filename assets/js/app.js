// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import { Socket } from "phoenix"
import { LiveSocket } from "phoenix_live_view"
import { hooks as colocatedHooks } from "phoenix-colocated/roda"
import { ResetForm } from "./hooks/reset"
import { Recorder } from "./hooks/recorder"
import { Markdown } from "./hooks/markdown"
import { Flatpickr } from "./hooks/flatpickr"
import { MarkdownCitations } from "./hooks/markdown_citations"
import AgGridHook from "./hooks/aggrid"
import FranceMap from "./hooks/france_map"
import { Autocomplete } from "./hooks/autocomplete"
import { Histogram } from "./hooks/histogram"
import topbar from "../vendor/topbar"

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: { _csrf_token: csrfToken },
  hooks: { ...colocatedHooks, Recorder, Markdown, MarkdownCitations, ResetForm, Flatpickr, AgGridHook, FranceMap, Autocomplete, Histogram, ExportHandler },
})

// Show progress bar on live navigation and form submits
topbar.config({ barColors: { 0: "#29d" }, shadowColor: "rgba(0, 0, 0, .3)" })
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({ detail: reloader }) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", e => keyDown = null)
    window.addEventListener("click", e => {
      if (keyDown === "c") {
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if (keyDown === "d") {
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}

window.addEventListener("phx:close:modal", (event) => {
  const id = document.getElementById(event.detail.id)
  id.dispatchEvent(new Event("click", { bubbles: true }));
});

// only when there are a select into a modal because sometimes the rendering of the dom is too fast
window.addEventListener("phx:open:modal", (event) => {
  const modal = document.getElementById(event.detail.id)
  liveSocket.execJS(modal, modal.getAttribute("data-show"))
});

window.addEventListener("phx:clipcopy", (event) => {
  if ("clipboard" in navigator) {
    navigator.clipboard.writeText(event.detail.id);
  } else {
    alert("Sorry, your browser does not support clipboard copy.");
  }
});

window.addEventListener("phx:open-drawer", (event) => {
  const checkbox = document.getElementById(event.detail.id);
  if (checkbox && !checkbox.checked) {
    checkbox.checked = true;
    checkbox.dispatchEvent(new Event("change", { bubbles: true }));
  }
});

// Export handler hook for CSV/PDF downloads
const ExportHandler = {
  mounted() {
    this.handleEvent("js-exec", ({ js }) => {
      try {
        eval(js);
      } catch (e) {
        console.error("js-exec error:", e);
      }
    });
  }
};
