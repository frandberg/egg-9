# src/application/

Module `application`: the contract between an app and whatever runs it. **What an app declares**:
`Needs`, on its own type — its outputs, whether it takes the device, its step, what closing means.
**What it is handed**: `Context(App)`. **What it may ask**: `Request`. **How something runs one**:
`Hosted(App)`. The runtime is one host; the editor, playing its game, is another. **What a program
declares to the runtime**: a `Desc`, the app and the platform it runs on.

The root `CLAUDE.md` holds the layering diagram and the project-wide principles. `src/core/CLAUDE.md`
holds the interfaces the context hands out (`Gpu.Context`, `Assets`, `Input`, `WindowSystem.Output`,
`Clipboard`); `src/runtime/CLAUDE.md` holds the run loop that drives the contract. The design and
what it replaced: `docs/design/app-is-the-game.md`.

## Its own module

- **Between `core` and the two sides of the contract.** The runtime imports it to run an app; every
  app imports it to be one — the sandbox's game, the editor. It used to be `core.application`, but
  `core` is the vocabulary engine code programs against, and the engine never names this.
- **Not in `runtime`.** Every app would then import the runtime module to name its context — and with
  it the concrete backends, Vulkan and GLFW, and their link libraries, into the editor's test binary
  among others. A contract module both sides import is the usual shape for exactly that reason.
  `Assets` stays an interface either way, and needs to: the editor serves its game an `Assets` over
  the runtime's.
- **Named `application`, not `app`**: `src/runtime/main.zig` already imports the program being built
  as `"app"`.

## The app is the game — a reversal

- **There is one kind of program, an app, and anything may run one.** There were two: the
  `Application` the runtime ran, which made its own window, and the game (`engine.game`) a host ran,
  which never saw one, glued by `shell.Shell`. The split existed so the editor could play its game,
  and it put a layer between every project and the runtime that needed a name nobody liked. The editor
  now hosts its game the way the runtime does: as an app (`Hosted`), handed a `Context` the editor
  fills. `engine.game` and the `shell` module went.
- **The obvious alternative — the game becomes today's `Application`, and the editor fakes a
  `RuntimeContext` for it — loses**: the editor could not build what the runtime handed an app, a
  context of the runtime's own services and a window the app would create. So the contract became
  what any host can fill, and the window stopped being the app's to make.

## What an app declares (`Needs`)

- **Declared on the app's type, not the program's `Desc`**, so every host reads it — the editor needs
  a game's outputs and step as much as the runtime does. `Desc` holds only what is the program's: the
  app, and the platform (window system, GPU backend and tuning).
- **Outputs: one window spec per tag of the app's `Output` enum** (`std.enums.EnumFieldStruct`), so a
  tag without a spec, or a spec for no tag, is a compile error. The spec is a hint: the runtime makes a
  window that size and title, the editor opens a panel that size.
- **`gpu`, `time_step`, `on_close`.** `gpu = false` is a headless app, which needs no GPU of the
  platform. The step is the app's because a game's physics is tuned to it — `Desc.fixed_time_step`
  before, the runtime's 60 Hz before that; build it from nanoseconds, since `fromSeconds(1 / 60)` is
  `0`. `on_close = .ask` hands `window_quit` to `onEvent` and quits only when `onUpdate` returns
  `.quit` — the editor's unsaved-changes guard.
- **An app never creates a window or a surface — a reversal of "apps own their window".** That rule
  held because a game had to be hostable and its window was the part that could not be. A declared
  output a host provides solves that without the app owning anything. What an app keeps is the use of
  what it declared (`WindowSystem.Output`: sizes, scale, cursor) and the clipboard.
  - **What it gives up, and how each comes back.** A second window is a second declared output. A
    window that settings decide is resized through its output once that method exists — none of
    fullscreen, title or size changes does yet. A window made on demand — ImGui panels dragged out
    into OS windows, the editor's own case — would be a declared-dynamic capability only the runtime
    provides. None is built; each is a compile error until it is.
  - **The same principle for what is not built**: an app holds no deployment facts. A network
    endpoint would be a declared name (`.server`) its host binds — from a config file, the command
    line, a test harness — never an address in app code.

## What an app is handed (`Context`)

- **A plain struct any host fills**: allocator, io, the device (when `gpu`), the assets, the clipboard
  (when it has outputs), each output, and the environment for `userConfigDir`. Nothing in it is the
  runtime's own type.
- **Generic over the app's own declarations, never the platform `Config`.** The same app is one type
  under every host. A context that changed with the config made the game a different type under two
  configs differing in anything — the reason `Game(config)` was undone, and `RuntimeContext(config)`
  with it.
- **The tag is the handle: `ctx.output(.main)`, `ctx.outputOf(event)`.** No runtime id to store, no
  lookup that can fail, a typo is a compile error, a switch over outputs is exhaustive. `outputOf` maps
  an event to the output it is about by the output's `id`, which the runtime's events already carry
  and the editor rewrites into (`imgui.Viewport.mapEvent`). Tested, inverted to answer the first tag.
- **`userConfigDir(allocator, app)` is where an app keeps a user's settings** — Application Support,
  `%APPDATA%`, `$XDG_CONFIG_HOME` — computed by `paths.zig` from the environment. It replaced the raw
  environment on the context. What the runtime decides from the environment (`EGG9_TRANSFER_QUEUE`,
  the Vulkan SDK) stays the runtime's. `paths.zig` is this module's, not `utils`': where an
  application keeps settings is platform policy about applications.

## The methods, and `check`

- `onInit(self: *App, ctx: Context(App)) !void`, `onDeinit(self: *App) void`,
  `onUpdate(self: *App, input: Input, time_step) !Request`, and optionally `onRender(self, frame)` and
  `onEvent(self, event)`. `on*` because something else drives every call — the runtime or a host.
- **`check(App)` names what an app gets wrong, with the signature it expected**; `validate` is the
  same as a compile error, and every host calls it. It was `engine.game.check`, and before that a few
  `@compileError`s inside `reflect`'s thunks that fired only when a thunk was analysed. Its tests run
  fake apps through it — harmless, since a check reads types and calls nothing.
- **`onUpdate` returns a `Request`** — `.quit` today — instead of calling `ctx.quit()`. A host
  intercepts a returned value with no setup: the runtime ends the program, the editor stops playing.
- **`onEvent` returns nothing.** It once returned a "handled" `bool` for a layer stack that was never
  built. Routing events between the things an app composes is the app's job
  (`core.InputState.forwards`).
- **An app is initialised where it lives: `onInit(self: *App, …)`** — a reversal. `onInit` returned
  the app by value and the runtime copied it, so nothing in an app could point into itself, and
  breaking that was undefined behaviour with no error. `check` refuses the old shape by name.
  - **Write the struct whole, then work on it.** The slot is undefined memory, so a field-by-field
    `onInit` silently drops every default. Build what can fail into locals with their `errdefer`s,
    then `self.* = .{ … }` once — a literal, which applies the defaults — and never one that reads
    `self.x`, since a result location may alias what it is built from. `Hosted`'s
    `"an app is initialised where it lives, defaults included"` pins it.

## How something runs an app (`Hosted`)

- **The app, the input it reads, and the rule for clearing its edges — the part every host writes
  the same way.** The runtime runs every program's app through it; the editor runs its game through it.
  There was no type erasure to keep: the runtime is generic over the app, so the function-pointer
  `Application(config)` and `reflect`'s thunks went.
- **Edges are cleared after every step, whether the app updated or not** — `tick` updates and clears,
  `idle` only clears. After the app has read them and before the next events: `InputState`'s own
  "clear before the drain", by another route. Skipping the clear while a host holds its app still
  fires a press made meanwhile on the resume; clearing before the update hides every press. It fails
  silently, so it is written once. Tested on a fake app, each rule inverted.
- **Pausing is the host's.** Only the editor holds its game still; it calls `idle` instead of `tick`.
- **`feed` folds an event and hands it to `onEvent`**, so a hosted app hears what its host routes to
  it and nothing else.
