# src/application/

Module `application`: the contract between the runtime and the program it runs. **What an
application is**: a `Desc` (its type, its platform `Config` and its fixed time step), and the `on*`
methods `reflect.zig` adapts into the function-pointer `Application(config)`. **What the runtime
hands it**: `RuntimeContext(config)`, and `Presentation` (surfaces for its windows).

The root `CLAUDE.md` holds the layering diagram and the project-wide principles. `src/core/CLAUDE.md`
holds the interfaces the context hands out (`Gpu.Context`, `Assets`, `Input`, the window system);
`src/runtime/CLAUDE.md` holds the run loop that drives the contract.

## Its own module

- **Between `core` and the two sides of the contract.** The runtime imports it to drive an app; the
  programs it runs import it to be one — `shell`, the editor. It used to be `core.application` and
  `core.Presentation`, but `core` is the vocabulary engine code and applets program against, and
  neither ever names this: an applet is handed `engine.applet.Services`, plain fields, and the engine
  re-exported the contract only to pass it through.
- **Not in `runtime`, which root `CLAUDE.md` priority 4 proposed.** Every program would then import
  the runtime module to name its context — and with it the concrete backends, Vulkan and GLFW, and
  their link libraries, into the editor's test binary among others. A contract module both sides
  import is the usual shape for exactly that reason.
  - **What the proposal promised and this does not give: concrete types in the context.** Priority 4
    hoped `RuntimeContext` could then hold the runtime's own types, so `Assets` would not need a
    vtable for one implementation. A sibling module cannot see the runtime's types either, so
    `Assets` stays an interface — and since the editor serves its edited tilemaps to a hosted applet
    as a second `Assets` over the runtime's, an interface is what it needs to be anyway.
- **`engine.game.Shell` left the engine for a module of its own (`src/shell/`) at the same time.**
  It is the one piece that needs both the applet interface and this contract; anywhere else, either the
  engine would name the runtime's contract or the runtime would depend on the engine.
- **Named `application`, not `app`**: `src/runtime/main.zig` already imports the program being built
  as `"app"`.

## The contract

- `Application(config)` is the function-pointer table (create/destroy/update/on_event/on_render) and
  `RuntimeContext(config)` is how an app reaches runtime services. The comptime parameter is `Config`
  from `src/config/root.zig` (`window_system`, `gpu`); it gates which fields and accessors exist, so
  calling a service that isn't enabled is a `@compileError`, not a runtime failure.
  - **`Config.gpu` says what the app needs — `rendering`, `presentation` — and only optionally which
    backend** (`backend`, defaulting to Vulkan with its tuning: frames in flight, table sizes). The
    flags used to live inside the Vulkan struct beside that tuning, so every app named the backend to
    say it draws; they mean the same on any backend, so they are `GpuConfig`'s own.
- `reflect.zig` adapts a concrete `Application.zig`-style struct (with `onInit`/`onUpdate`/etc.
  methods) into the function-pointer interface. **`onInit` is the only place an app receives
  services** — everything else gets `*anyopaque` → `*App`, so the app must copy what it needs out of
  the context.
- **An app is initialised where it lives: `onInit(self: *App, ctx) !void`** — a reversal. `onInit`
  returned the app by value and the runtime copied it into the heap slot it allocated, so nothing in
  an app could point into itself, and breaking that was undefined behaviour with no error: the
  pointer dangled after the copy. It had already bent an API — the editor's scene drawing took its
  asset set on every call rather than holding a pointer — and an `Assets` over the editor's own tile
  edits needs a stable address outright. Now the runtime allocates the slot and `onInit` fills it,
  and `reflect` refuses the old signature with a sentence. The applet interface follows the same rule
  (`init(self: *Applet, …)`, `engine.applet`), and so does `Hosted.start`.
  - **Write the struct whole, then work on it.** `allocator.create` returns undefined memory, so a
    field-by-field `onInit` silently drops every default (`play: ?Hosted = null` becomes garbage).
    Build what can fail into locals with their `errdefer`s, then `self.* = .{ … }` once — a literal,
    which applies the defaults — and never one that reads `self.x`, since a result location may alias
    what it is built from. A part initialised in place itself (`Hosted.start`) gets `undefined` in the
    literal and its own call after. `"an app is initialised where it lives, defaults included"` fails
    both ways: initialised in a local and copied, and assigned field by field.
- **`RuntimeContext.userConfigDir(allocator, app)` is where an app keeps a user's settings** —
  Application Support, `%APPDATA%`, `$XDG_CONFIG_HOME` — computed by `paths.userConfigDir` (beside this file) from
  the environment the runtime holds. It replaced `RuntimeContext.environ`, the raw process
  environment handed to every app for one caller's settings path (the editor's layout), which also
  had the engine re-export `utils.paths`. The runtime reads the environment; an app asks for what it
  needs from it. What the runtime decides from the environment (`EGG9_TRANSFER_QUEUE`, the Vulkan
  SDK) stays the runtime's.
  - **`paths.zig` is this module's, not `utils`' — a move.** Where an application keeps a user's
    settings is platform policy about applications, and this contract is its one caller; `utils` is
    containers and identity (root `CLAUDE.md`, Structure). Its per-platform test moved with it.
- **`onEvent` returns nothing.** It returned a `bool` — "handled", for a layer stack that was never
  built — which the runtime discarded and every app answered `true`. Routing events between the
  things an app composes is the app's job (`core.InputState.forwards`). An app still declaring
  `!bool` fails in the reflect thunk (`value of type 'bool' ignored`) rather than having its answer
  dropped silently.

## Presentation

- **Surfaces are the presentation service's, from creation to destruction — a reversal.** An app
  creates one for its window (`Presentation.createSurfaceForWindow`) and destroys it
  (`Presentation.destroySurface`); **the runtime keeps it its window's size**: it records which
  window each surface shows (`runtime/SurfacePairs.zig`) and resizes the surface on `window_resized`
  before the app hears of it. `Gpu.Context` has no surface lifecycle any more.
  - The resize is not optional, though it looks it: the swapchain rebuilds itself on
    `OutOfDateKHR`/`suboptimal` from `VkSurfaceCapabilitiesKHR.currentExtent`, authoritative on
    macOS, Windows and X11, but on Wayland that is `0xFFFFFFFF` by design and the surface knows only
    the size it was last told.
  - **It used to be the app's** (`Gpu.Context.resizeSurface`, "whoever created the surface calls
    it"), on the argument that a window→surface map was new runtime state for a platform that could
    not be exercised here. But the runtime already creates the pairing, two hosts had each repeated
    the same forwarding line (the shell and the editor), and a third would forget it — silently,
    except on Wayland. And a surface's lifecycle was split across two services: created through
    `Presentation`, destroyed through either it or `Gpu.Context`, resized only through the latter —
    so any holder of the device, a hosted applet included, could destroy its host's surface. The
    table's test fails when its lookup ignores the window and when a destroyed surface is kept.
