# src/application/

Module `application`: the contract between an app and whatever runs it. **What an app declares**:
a `Declaration`, on its own type — its canvases, whether it takes the device, its step, what closing
means. **What it is handed**: `Context(declaration)`. **What it may ask**: `Request`. **How something runs
one**: `Hosted(App)`. The runtime is one host; the editor, playing its game, is another. **What a
program declares to the runtime**: a `Desc` — the app, the platform it runs on, and the window each
canvas becomes.

The root `CLAUDE.md` holds the layering diagram and the project-wide principles. `src/core/CLAUDE.md`
holds the interfaces the context hands out (`Gpu.Context`, `Assets`, `Input`, `WindowSystem.Canvas`,
`Clipboard`); `src/runtime/CLAUDE.md` holds the run loop that drives the contract. The design and
what it replaced: `docs/design/app-is-the-game.md`.

## Its own module

- **Between `core` and the two sides of the contract.** The runtime imports it to run an app; every
  app imports it to be one — the platformer's game, the editor. It used to be `core.application`, but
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

## What an app declares (`Declaration`)

- **Declared on the app's type, not the program's `Desc`**, so every host reads it — the editor needs
  a game's canvases and step as much as the runtime does:
  ```zig
  pub const declaration: application.Declaration = .{
      .canvases = &.{.main},
      .gpu = true,
      .time_step = application.hertz(60),
      .on_close = .quit,
      .reload_assets = false,
  };
  ```
- **Every field is written out; none has a default — a reversal.** It was `pub const needs:
  application.Needs(@This())`, which ran every app on the GPU at 60 Hz, quitting on close, unless it
  said otherwise: decisions nobody reading the app could see. A declaration is short enough to write
  whole, and reads as what the app is.
- **Canvases are named by enum literals: `.canvases = &.{ .main, .map }`.** The engine makes the enum
  (`CanvasName(App)`, with `@Enum`), so a typo is still a compile error and a `switch` over canvases is
  still exhaustive — and every type stays the engine's. **A reversal of the app's own `Output` enum**:
  the runtime's and the editor's tables were keyed by a type the app invented, which nothing reading
  the engine could find. Strings were the other way out, and lose the compile errors. A canvas listed
  twice is refused by `check`.
- **"Canvas", not "output".** "Output" said nothing of a size or a pointer, and read as whatever an app
  produces. A canvas is drawn into, has a size, takes input — and, like an HTML canvas, leaves the
  title and layout to what holds it.
- **`gpu`, `time_step`, `on_close`.** `gpu = false` is a headless app, which needs no GPU of the
  platform. The step is the app's because its physics is tuned to it — `Desc.fixed_time_step`
  before, the runtime's 60 Hz before that; `application.hertz(60)` builds it from nanoseconds, since
  `fromSeconds(1 / 60)` is `0`: both operands are comptime integers. It was, for a while, as the
  runtime's `fixed_time_step` — `onUpdate` saw a zero delta and the loop never limited its rate
  (tested, inverted against exactly that). `on_close = .ask` hands
  `window_quit` to `onEvent` and quits only when `onUpdate` returns `.quit` — the editor's
  unsaved-changes guard.
- **`reload_assets`: whether its host reads assets again when a build changes them, while it runs.**
  The runtime then looks at its manifest once a second (`src/runtime/CLAUDE.md`), and what an
  accessor handed out is valid until `Assets.revision` moves (`src/core/CLAUDE.md`). **Opt-in, and
  written out like every field**, because the obvious default is wrong for most games: one that
  builds its quads from an atlas once, at load — the platformer — would draw destroyed textures after a
  reload. An app saying `true` builds again whatever it made from an asset when the revision moves; the
  editor does (`editor/CLAUDE.md`). A host playing an app does not reload for it: the editor restarts
  its game instead, which loads afresh.
- **What a canvas becomes is the host's — under the runtime, the program's `Desc.windows`.** A
  window's title and size are facts about one way of running the app: the editor shows the same
  canvas as a panel it sizes itself. **A reversal**: they were declared on the app (`Needs.outputs`),
  and the editor opened a game's panel at the game's window size. `Desc` is
  `{ app, platform, windows }`, `windows` a list of `{ canvas, spec }` keyed by canvas name, and
  `validateDesc` refuses a declared canvas with no window, a window for a canvas not declared, and a
  canvas given two — each a sentence naming the canvas (tested, each inverted, and each seen to fire on
  the platformer's `app_desc`).
  - **A plain type, not one made from the app — a reversal.** It was `Desc(App)`, its `windows` a
    struct of one field per canvas, so a missing window was Zig's own "missing struct field" for free.
    The cost was that the type depended on the app: the runtime could not name it in its signature, so
    it took `anytype` and checked by hand that it was handed a `Desc(App)` at all. With the app a field
    (`app: type`, so a `Desc` exists only at compile time, as a `Declaration` does) the runtime is
    `Runtime(comptime desc: application.Desc)`, and the windows are named as the declaration names
    canvases — by literal.
- **An app never creates a window or a surface — a reversal of "apps own their window".** That rule
  held because a game had to be hostable and its window was the part that could not be. A declared
  canvas a host provides solves that without the app owning anything. What an app keeps is the use of
  what it declared (`WindowSystem.Canvas`: sizes, scale, cursor) and the clipboard.
  - **What it gives up, and how each comes back.** A second window is a second declared canvas. A
    window that settings decide is resized through its canvas once that method exists — none of
    fullscreen, title or size changes does yet. A window made on demand — ImGui panels dragged out
    into OS windows, the editor's own case — would be a declared-dynamic capability only the runtime
    provides. None is built; each is a compile error until it is.
  - **The same principle for what is not built**: an app holds no deployment facts. A network
    endpoint would be a declared name (`.server`) its host binds — from a config file, the command
    line, a test harness — never an address in app code.

## What an app is handed (`Context`)

- **A plain struct any host fills**: allocator, io, the assets, the environment for `userConfigDir`,
  and what it provides of what was declared — `device`, `system_clipboard`, `canvases`. Nothing in it
  is the runtime's own type.
  - **Every host builds it through `Context(declaration).init`**, which asserts that what was declared
    is there — the device, and the clipboard where there is a canvas — so a host's mistake fails at the
    host, not as a panic in the app at its first `ctx.gpu()`. The runtime and the editor's play both
    build through it.
- **One shape for every app; the declaration decides which calls compile.** The app reads what it
  declared through checked methods: `ctx.gpu()` in an app declaring `.gpu = false`, `ctx.clipboard()`
  in one with no canvas, and `ctx.canvas(.map)` with no `.map` are each a compile error at that call,
  as a sentence naming what to declare. Each was seen to fire, by a temporary test per error.
  - **A reversal: the type changed shape.** The device and the clipboard were fields that turned
    `void` when not declared, which the user found too implicit — the type of `ctx.gpu` depending on
    a line elsewhere.
  - **Why not one opaque context, the obvious alternative.** A call through a vtable cannot tell which
    app it is in, so it can only fail at run time; and a `@compileError` behind a vtable entry fires
    when the table is built, whether the app calls it or not. A compile error at the wrong call needs
    the declaration where the call is compiled — in the type.
  - **`canvas` takes its name as a literal**, so an undeclared one gets that sentence rather than
    Zig's "no member" over the whole declaration printed out. A name chosen at run time, from
    `findCanvas`, picks its canvas through a `switch`.
- **Generic over the declaration, not the app (`Context(declaration)`), and never the platform
  `Config`.** The declaration is all it checks: two apps declaring the same things are handed the same
  type, and a test needs a declaration, not a fake app. It was `Context(App)`. A context that changed
  with the config made the game a different type under two configs differing in anything — the
  reason `Game(config)` was undone, and `RuntimeContext(config)` with it. A declaration is
  compile-time-known where an app writes it, as a container-level constant; a local one in a function
  is not, and cannot parameterise a context.
- **The name is the handle: `ctx.canvas(.main)`, `ctx.findCanvas(event)`.** No runtime id to store, no
  lookup that can fail, a name not declared is a compile error, a switch over canvases is exhaustive.
  A `Canvas` is a plain value an app may also keep in a field. `findCanvas` maps an event to the canvas
  it is about by the canvas's `id`, which the runtime's events already carry and the editor rewrites
  into (`imgui.Viewport.mapEvent`). Tested, inverted to answer the first name.
- **`userConfigDir(allocator, app)` is where an app keeps a user's settings** — Application Support,
  `%APPDATA%`, `$XDG_CONFIG_HOME` — computed by `paths.zig` from the environment. It replaced the raw
  environment on the context. What the runtime decides from the environment (`EGG9_TRANSFER_QUEUE`,
  the Vulkan SDK) stays the runtime's. `paths.zig` is this module's, not `utils`': where an
  application keeps settings is platform policy about applications.

## The methods, and `check`

- `onInit(self: *App, ctx: Context(declaration)) !void`, `onDeinit(self: *App) void`,
  `onUpdate(self: *App, input: Input, time_step) !Request`, and optionally `onRender(self, frame)` and
  `onEvent(self, event)`. `on*` because something else drives every call — the runtime or a host.
- **`check(App)` names what an app gets wrong, with the signature it expected**; `validate` is the
  same as a compile error, and every host calls it. It requires the declaration, by a sentence, and
  refuses a canvas listed twice (tested, inverted). It was `engine.game.check`, and before that a few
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

## A game as a library (`library.zig`)

- **What lets the editor reload a game's code while it stays open**: the game built as a dynamic
  library, its one export `egg9_game` (`library.exportGame(Game)`, in the library's root) returning a
  `GameApi`. Only the editor loads one; a standalone or exported game is compiled into the runtime as
  ever. A game is written the same either way.
- **The comptime contract stays inside the library.** A game is generic over its declaration —
  `Context(Game.declaration)`, `Hosted(Game)` — which a host loading any game cannot name. So
  `GameApi` carries the declaration's facts at run time (canvas names, the device, the step,
  `on_close`), the game's size and alignment for the host to allocate it (`GameApi.allocate`, through
  the allocator's raw calls since the alignment is a run-time value), and calls taking it as an
  opaque pointer: `start` with a `Lent` — the host's allocator, assets, environment, device, clipboard,
  and canvases by name, from which the library builds the context and checks it — then `stop`,
  `feed`, `tick`, `idle`, `render`. The calls are `Hosted`'s, so a game played from a library runs
  exactly as one compiled in.
- **Trusted within one fingerprint; three things are each binary's own regardless.** Both binaries
  come from one compiler, target, mode and engine (the fingerprint, `build/CLAUDE.md`), so Zig's own
  layouts and calling convention match and everything `GameApi` passes is plain Zig. But:
  - **error values** are numbered per binary: an error the game returns goes back as its *name*
    (a `?[*:0]const u8`, `null` for success) — the host only reports it — and one the host's interfaces
    return is translated by name in the library (`core.boundary`, set up by `install`);
  - **logging** is each binary's: a library's root takes `library.std_options`, whose `logFn` forwards
    each line to the host's (`Host.log`), so the game's lines reach the editor's Log;
  - **`std.Io`'s** vtable returns error sets of its own, so the game's I/O is a `std.Io.Threaded` made in
    the library at `start`, never the host's. The allocator is the host's: it returns no errors.
- Tested on fake games: started in host memory, stepped, a request and an error carried back (the error
  as its name — inverted: a failed tick reporting success fails it), and a start refused, by name, when
  the host lends no canvas the game declared.
