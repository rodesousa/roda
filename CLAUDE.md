# Claude Instructions

## Technical Debt Tracking

Use `@moduledoc` as an inventory for technical debt. Add a `## Technical Debt` section with TLDR items:

```elixir
@moduledoc """
Module description here.

## Technical Debt

- TLDR: Short description of what needs to be fixed/removed
- TLDR: Another item
"""
```

## Documentation Standards

When adding documentation to code:

- **Write in English**
- **Start with a verb** (e.g., "Returns", "Lists", "Creates", "Uploads")
- **Include an example with `iex>`**

### Example

```elixir
@doc """
Lists all objects in the specified bucket.

## Example

    iex> Minio.list("roda")
    {:ok, %{body: %{contents: []}}}
"""
def list(bucket) do
  # ...
end
```

## Frontend Standards

When building UI components:

- **Use DaisyUI components as much as possible**
- **Prefer DaisyUI utility classes over custom Tailwind**
- **Leverage DaisyUI themes for consistent styling**
- **ALWAYS use form components from `lib/roda_web/components/core_components.ex`**
  - Use `<.input>` instead of raw `<input>`, `<textarea>`, `<select>` tags
  - Never write raw HTML form elements directly
  - The core components handle styling, errors, and accessibility automatically
- **ALWAYS use `gettext/1` for all user-facing text**
  - Every string displayed to the user MUST be wrapped in `gettext("Your text here")`
  - This includes: labels, placeholders, buttons, titles, descriptions, error messages, etc.
  - Example: `<h1>{gettext("Welcome")}</h1>` instead of `<h1>Welcome</h1>`
  - Example: `placeholder={gettext("Enter your name")}` instead of `placeholder="Enter your name"`

### Common DaisyUI Components

**Buttons:**
```heex
<button class="btn btn-primary">Primary</button>
<button class="btn btn-secondary">Secondary</button>
<button class="btn btn-accent">Accent</button>
<button class="btn btn-ghost">Ghost</button>
```

**Forms:**
```heex
<!-- Use core_components.ex forms -->
<.input type="text" name="username" label="Username" placeholder="Type here" />
<.input type="email" name="email" label="Email" />
<.input type="password" name="password" label="Password" />
<.input type="select" name="role" label="Role" options={["Admin", "User"]} prompt="Choose a role" />
<.input type="textarea" name="bio" label="Bio" placeholder="Tell us about yourself" />
<.input type="checkbox" name="terms" label="I agree to the terms" />
```

**Cards:**
```heex
<div class="card bg-base-100 shadow-xl">
  <div class="card-body">
    <h2 class="card-title">Card title</h2>
    <p>Card content</p>
    <div class="card-actions justify-end">
      <button class="btn btn-primary">Action</button>
    </div>
  </div>
</div>
```

**Modals:**
```heex
<dialog id="my_modal" class="modal">
  <div class="modal-box">
    <h3 class="font-bold text-lg">Modal title</h3>
    <p class="py-4">Modal content</p>
    <div class="modal-action">
      <form method="dialog">
        <button class="btn">Close</button>
      </form>
    </div>
  </div>
</dialog>
```

**Alerts:**
```heex
<div class="alert alert-info">
  <span>Info alert</span>
</div>
<div class="alert alert-success">
  <span>Success alert</span>
</div>
<div class="alert alert-warning">
  <span>Warning alert</span>
</div>
<div class="alert alert-error">
  <span>Error alert</span>
</div>
```

## LiveView URL Parameters Pattern

When a LiveView needs to react to URL query parameters (e.g., `?analysis_id=xxx`):

1. **Use `handle_params/3`** to read URL params and update assigns
2. **Use `<.link patch={...}>`** in templates to navigate with query params
3. **Separate param logic** into a private `apply_params/2` function

### Example - handle_params Pattern

```elixir
# In mount, don't handle params - let handle_params do it
@impl true
def mount(_params, _session, socket) do
  socket = assign(socket, base_assigns())
  {:ok, socket}
end

# handle_params is called after mount AND on every patch navigation
@impl true
def handle_params(params, _uri, socket) do
  socket = apply_params(socket, params)
  {:noreply, socket}
end

# Pattern match on expected params
defp apply_params(socket, %{"analysis_id" => id}) do
  analysis = Enum.find(socket.assigns.analysis, &(&1.id == id))

  if analysis do
    socket
    |> assign(:selected_analysis, analysis)
    |> assign(:view_mode, :analysis)
  else
    assign(socket, :selected_analysis, nil)
  end
end

# Fallback for no params
defp apply_params(socket, _params) do
  assign(socket, :selected_analysis, nil)
end
```

### Template Navigation

```heex
<!-- Use patch to update URL without full page reload -->
<.link patch={~p"/lucille5/#{@session_id}?analysis_id=#{analysis.id}"}>
  View Analysis
</.link>

<!-- Remove param by patching without it -->
<.link patch={~p"/lucille5/#{@session_id}"}>
  Back to data
</.link>
```

### When to Use

- **URL params**: For state that should be shareable/bookmarkable (selected item, filters)
- **Local assigns**: For ephemeral UI state (tabs within a view, modal open/close)

## LLM JSON Schema Standards (OpenAI Structured Outputs)

When creating JSON schemas for `LLM.generate_object/3` with OpenAI:

- **ALWAYS add `additionalProperties: false`** on EVERY object in the schema
- This includes nested objects, items in arrays, etc.
- OpenAI strict mode requires this on ALL objects without exception

### Example - Correct Schema

```elixir
%{
  type: "object",
  additionalProperties: false,  # Required!
  properties: %{
    name: %{type: "string"},
    items: %{
      type: "array",
      items: %{
        type: "object",
        additionalProperties: false,  # Required on nested objects too!
        properties: %{
          label: %{type: "string"},
          value: %{type: "integer"}
        },
        required: ["label", "value"]
      }
    }
  },
  required: ["name", "items"]
}
```

### Common Mistake - Missing additionalProperties

```elixir
# BAD - Will fail with OpenAI strict mode
args: %{
  type: "object",
  description: "Arguments for the tool"
  # Missing additionalProperties: false!
}

# GOOD
args: %{
  type: "object",
  additionalProperties: false,
  description: "Arguments for the tool",
  properties: %{...},
  required: [...]
}
```

### Union Types (Multiple Variants)

**WARNING**: OpenAI strict mode requires ALL properties to be in the `required` array. You cannot have optional fields!

When an object can have different properties based on context (like tool args), define ALL possible properties and make ALL of them required. The LLM will provide empty values for unused fields:

```elixir
args: %{
  type: "object",
  additionalProperties: false,
  properties: %{
    # Common to all tools
    topic: %{type: "string"},
    # For tool A (empty array if not used)
    poles: %{type: "array", items: %{...}},
    # For tool B (empty string if not used)
    pour_phrase: %{type: "string"},
    contre_phrase: %{type: "string"}
  },
  # ALL properties must be required with OpenAI strict mode!
  required: ["topic", "poles", "pour_phrase", "contre_phrase"]
}
```

Then in your normalization code, filter out empty values:

```elixir
defp normalize_args("opinion_polarization", args) do
  %{
    topic: args["topic"],
    poles: args["poles"] || []  # Will have actual values
  }
  # pour_phrase/contre_phrase will be "" - ignore them
end
```
