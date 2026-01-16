import type { ViewHook } from "phoenix_live_view"

// Classes for highlight styling
const HIGHLIGHT_CLASSES = ["bg-primary", "text-primary-content"]

interface AutocompleteHook extends ViewHook {
  input: HTMLInputElement | null
  dropdown: HTMLUListElement | null
  selectedIndex: number
  suggestions: string[]
  debounceTimer: number | null
  handleKeydown: (e: KeyboardEvent) => void
  handleInput: (e: Event) => void
  handleBlur: (e: FocusEvent) => void
}

export const Autocomplete: AutocompleteHook = {
  input: null,
  dropdown: null,
  selectedIndex: 0,
  suggestions: [],
  debounceTimer: null,
  handleKeydown: () => {},
  handleInput: () => {},
  handleBlur: () => {},

  mounted() {
    this.input = this.el.querySelector("input[data-autocomplete-input]")
    this.dropdown = this.el.querySelector("[data-autocomplete-dropdown]")
    this.selectedIndex = 0
    this.suggestions = []

    if (!this.input || !this.dropdown) {
      console.error("Autocomplete: missing input or dropdown element")
      return
    }

    // Handle keyboard navigation
    this.handleKeydown = (e: KeyboardEvent) => {
      // If no suggestions visible, let the form handle Enter normally
      if (this.suggestions.length === 0) return

      switch (e.key) {
        case "ArrowDown":
          e.preventDefault()
          // Cancel any pending search to avoid resetting selection
          if (this.debounceTimer) {
            clearTimeout(this.debounceTimer)
            this.debounceTimer = null
          }
          this.selectedIndex = Math.min(this.selectedIndex + 1, this.suggestions.length - 1)
          this.updateHighlight()
          break

        case "ArrowUp":
          e.preventDefault()
          // Cancel any pending search to avoid resetting selection
          if (this.debounceTimer) {
            clearTimeout(this.debounceTimer)
            this.debounceTimer = null
          }
          // Allow going to -1 (no selection = use typed value)
          this.selectedIndex = Math.max(this.selectedIndex - 1, -1)
          this.updateHighlight()
          break

        case "Enter":
          // If a suggestion is selected (index >= 0), use it
          if (this.selectedIndex >= 0 && this.suggestions[this.selectedIndex]) {
            e.preventDefault()
            this.selectSuggestion(this.suggestions[this.selectedIndex])
          } else {
            // index = -1: let form submit with typed value
            this.hideSuggestions()
          }
          break

        case "Escape":
          e.preventDefault()
          this.hideSuggestions()
          break
      }
    }

    // Handle input changes with debounce
    this.handleInput = (e: Event) => {
      const value = (e.target as HTMLInputElement).value

      if (this.debounceTimer) {
        clearTimeout(this.debounceTimer)
      }

      this.debounceTimer = window.setTimeout(() => {
        this.pushEvent("autocomplete:search", { query: value })
      }, 300)
    }

    // Handle blur - hide suggestions after delay
    this.handleBlur = () => {
      setTimeout(() => {
        this.hideSuggestions()
      }, 200)
    }

    this.input.addEventListener("keydown", this.handleKeydown)
    this.input.addEventListener("input", this.handleInput)
    this.input.addEventListener("blur", this.handleBlur)

    // Receive suggestions from server
    this.handleEvent("autocomplete:suggestions", ({ suggestions }: { suggestions: string[] }) => {
      this.suggestions = suggestions
      this.selectedIndex = -1  // No pre-selection, user must press ↓ to select
      this.renderSuggestions()
    })

    // Clear suggestions on form submit
    this.handleEvent("autocomplete:clear", () => {
      this.suggestions = []
      this.hideSuggestions()
    })
  },

  destroyed() {
    if (this.input) {
      this.input.removeEventListener("keydown", this.handleKeydown)
      this.input.removeEventListener("input", this.handleInput)
      this.input.removeEventListener("blur", this.handleBlur)
    }
    if (this.debounceTimer) {
      clearTimeout(this.debounceTimer)
    }
  },

  renderSuggestions() {
    if (!this.dropdown) return

    if (this.suggestions.length === 0) {
      this.hideSuggestions()
      return
    }

    const highlightClass = HIGHLIGHT_CLASSES.join(" ")

    this.dropdown.innerHTML = this.suggestions
      .map((suggestion, index) => {
        // Only highlight if selectedIndex >= 0 and matches
        const isSelected = this.selectedIndex >= 0 && index === this.selectedIndex
        return `
          <li>
            <button
              type="button"
              data-index="${index}"
              class="w-full text-left px-3 py-2 rounded-lg transition-colors ${isSelected ? highlightClass : 'hover:bg-base-300'}"
            >
              ${this.escapeHtml(suggestion)}
            </button>
          </li>
        `
      })
      .join("")

    // Add click handlers to suggestions
    this.dropdown.querySelectorAll("button").forEach((btn) => {
      btn.addEventListener("mousedown", (e) => {
        e.preventDefault()
        const index = parseInt(btn.dataset.index || "0", 10)
        this.selectSuggestion(this.suggestions[index])
      })
    })

    this.dropdown.classList.remove("hidden")
  },

  updateHighlight() {
    if (!this.dropdown) return

    this.dropdown.querySelectorAll("button").forEach((btn, index) => {
      // selectedIndex = -1 means no suggestion selected (use typed value)
      if (index === this.selectedIndex && this.selectedIndex >= 0) {
        HIGHLIGHT_CLASSES.forEach(cls => btn.classList.add(cls))
        btn.classList.remove("hover:bg-base-300")
        btn.scrollIntoView({ block: "nearest" })
      } else {
        HIGHLIGHT_CLASSES.forEach(cls => btn.classList.remove(cls))
        btn.classList.add("hover:bg-base-300")
      }
    })
  },

  selectSuggestion(value: string) {
    if (!this.input) return

    this.input.value = value
    this.hideSuggestions()

    // Notify server of selection
    this.pushEvent("autocomplete:selected", { value })
  },

  hideSuggestions() {
    this.suggestions = []
    if (this.dropdown) {
      this.dropdown.innerHTML = ""
      this.dropdown.classList.add("hidden")
    }
  },

  escapeHtml(text: string): string {
    const div = document.createElement("div")
    div.textContent = text
    return div.innerHTML
  }
} as AutocompleteHook
