# src/application/

Module `application`: the contract between an app and whatever runs it. **What an app declares**:
a `Declaration`, on its own type — its canvases, whether it takes the device and audio, its step, what
closing means, whether it reloads assets, whether it starts on a scene. **What it is handed**:
`Context(declaration)`, and the scene it starts on. **What it may ask**: `Request`. **How something runs
one**: `Hosted(App)`. The runtime is one host; the editor, playing its game, is another. **What a
program declares to the runtime**: a `Desc` — the app, the platform it runs on, the window each
canvas becomes, and the scene it starts on. How to write an app is `root.zig`'s doc comment; this file holds why the contract is
shaped as it is.

The root `CLAUDE.md` holds the layering diagram and the project-wide principles. `src/core/CLAUDE.md`
holds the interfaces the context hands out (`Gpu.Context`, `Audio`, `Assets`, `Input`,
`WindowSystem.Canvas`, `Clipboard`); `src/runtime/CLAUDE.md` holds the run loop that drives the contract.

## Its own module

- **Between `core` and the two sides of the contract.** The runtime imports it to run an app; every
  app imports it to be one — the platformer's game, the editor. Not in `core`: `core` is the
  vocabulary engine code programs against, and the engine never names this.
- **Not in `runtime`.** Every app would then import the runtime module to name its context — and with
  it the concrete backends — a GPU backend and a window system — and their link libraries, into the editor's test binary
  among others. A contract module both sides import is the usual shape for exactly that reason.
  `Assets` stays an interface either way, and needs to: the editor serves its game an `Assets` over
  the runtime's.
- **Named `application`, not `app`**: `src/runtime/main.zig` already imports the program being built
  as `"app"`.

## One kind of program: the app

- **There is one kind of program, an app, and anything may run one.** The editor hosts its game the
  way the runtime does: as an app (`Hosted`), handed a `Context` the editor fills. So the contract is
  only what any host can fill, and the window is never the app's to make.
- **Not "the editor fakes the runtime's context for a game"**, the obvious alternative: the editor
  cannot build what a runtime-shaped context would hold — the runtime's own services, and a window the
  app creates.

## What an app declares (`Declaration`)

- **Declared on the app's type, not the program's `Desc`**, so every host reads it — the editor needs
  a game's canvases and step as much as the runtime does.
- **Every field is written out; none has a default.** A default is a decision nobody reading the app
  can see — the GPU, 60 Hz, quitting on close. A declaration is short enough to write whole, and reads
  as what the app is.
- **Canvases are named by enum literals: `.canvases = &.{ .main, .map }`.** The engine makes the enum
  (`CanvasName`, with `@Enum`), so a typo is a compile error, a `switch` over canvases is exhaustive,
  and every type stays the engine's. Not an enum the app defines: the runtime's and the editor's tables
  would be keyed by a type the app invented, which nothing reading the engine could find. Not strings:
  they lose the compile errors.
- **"Canvas", not "output".** "Output" says nothing of a size or a pointer, and reads as whatever an app
  produces. A canvas is drawn into, has a size, takes input — and, like an HTML canvas, leaves the
  title and layout to what holds it.
- **`gpu`, `time_step`, `on_close`.** `gpu = false` is a headless app, which needs no GPU of the
  platform. The step is the app's because its physics is tuned to it, and declaring it on the app is
  what lets the editor playing a game read it too. `application.hertz(60)` builds it from nanoseconds,
  because `fromSeconds(1 / 60)` is `0` — both operands are comptime integers — and a zero step hands
  `onUpdate` a zero delta and leaves the loop unlimited. `on_close = .ask` hands `window_quit` to
  `onEvent` and quits only when `onUpdate` returns `.quit` — the editor's unsaved-changes guard.
- **`audio`: whether the app is handed a view of its host's mixer** (`ctx.audio()`, a `core.Audio`).
  Declared, as the device is, because a host provides it at a cost: the runtime makes a mixer and opens
  the platform's output only for an app saying `true`, and an app making no sound says `false` and
  costs nothing. **What it is handed is a view rooted at a bus the host keeps** (`Audio.viewAt`): the
  runtime's mixer's root, or a bus a host hosting the app makes for it, which it can pause and destroy
  whole, taking every voice and bus the app forgot. Buses are the app's to make at run
  time, under that root; none is declared.
- **`reload_assets` is opt-in, and written out like every field**, because the obvious default is
  wrong for most games: one that builds its quads from an atlas once, at load — the platformer — would
  draw destroyed textures after a reload. The runtime's side is `src/runtime/CLAUDE.md`; what an
  accessor hands out is valid until `Assets.revision` moves (`src/core/CLAUDE.md`). An app saying
  `true` builds again what it made from an asset when the revision moves, as the editor does
  (`editor/CLAUDE.md`). A host playing an app does not reload for it: the editor restarts its game
  instead, which loads afresh.
- **`start_scene`: whether the host names the scene the app starts on.** An app saying `true` is
  handed it in `onInit` — under the runtime its program's `Desc.start_scene`, in the editor the scene
  being edited — and loads it itself, as it loads any scene. **The host says which; the app says what
  it means**: a game knows its scenes, each by its own code (`<scene>_entities`, its rules), so it
  dispatches on the handle and refuses one it has no code for, as an error from `onInit`. That is what
  lets the editor play whichever scene is open without the game hard-coding its first level, and a
  shipped program start where its program says.
  - **A parameter of `onInit`, not a field of `Context`.** An app keeps its context for its whole life;
    the start scene is true only while it starts, and later the app is on whatever scene it went on to.
    `check` refuses an `onInit` whose third parameter does not match the declaration, naming why.
  - **Declared, not every app's**: the editor is an app with no start scene — it opens a project from
    its command line or its settings — so it declares `false` and its `onInit` has no third parameter.
    A bool, not an enum of kinds of start: "a scene" and "nothing" are the two there are; another
    kind, a save file, would make it an enum then, every declaration a compile error until updated.
  - **A handle, never a parsed scene.** The host decides *which*; when to load and what to build stay
    the app's — loading is synchronous, so there is no moment only the host knows. The runtime hands
    over an asset id, as opaque to it as a texture's, and still never names the engine. A host-driven
    load callback is for asynchronous scene loading, where the host does know the moment
    (the README's Roadmap, streaming).
- **What a canvas becomes is the host's — under the runtime, the program's `Desc.windows`.** A
  window's title and size are facts about one way of running the app: the editor shows the same
  canvas as a panel it sizes itself, from its own choice rather than the game's window size.
  `validateDesc` refuses a declared canvas with no window, a window for a canvas not declared, and a
  canvas given two, each a sentence naming the canvas. **So is the scene it starts on**
  (`Desc.start_scene`): a program names one exactly when its app declares `start_scene`, or
  `validateDesc` says which is missing or extra. Written in the program from the generated names
  (`asset_names.level`), so a renamed scene breaks the build. Not `project.zon`'s `first_scene`, which
  is the scene the editor opens the first time — the editor's question, not the program's.
  - **`Desc` is a plain type with the app as a field (`app: type`), not a type made from the app.** A
    `Desc(App)` whose `windows` had one struct field per canvas would get Zig's "missing struct field"
    for free, but the type would depend on the app: the runtime could not name it in its signature and
    would take `anytype` and check by hand. As a plain type the runtime is
    `Runtime(comptime desc: application.Desc)`, and windows are named as canvases are — by literal. A
    `Desc` exists only at compile time, as a `Declaration` does.
- **An app never creates a window or a surface.** A declared canvas a host provides is what makes an
  app hostable without the app owning anything. What an app keeps is the use of what it declared
  (`WindowSystem.Canvas`: sizes, scale, cursor), the clipboard — the system's, or its host's own
  where the host has no window system (the runtime run headless) — and the gamepads' motors, the
  system's or none.
  - **Gamepads are not declared**: their input arrives as keys' does, and their motors come with a
    canvas, as the clipboard does (`ctx.gamepads()`), since a pad is heard only where a window is in
    front. Watching for pads costs a host nothing it would notice, and a flag would be one more field in
    every declaration for it.
  - **What it gives up, and how each comes back.** A second window is a second declared canvas. A
    window that settings decide is resized through its canvas once that method exists — none of
    fullscreen, title or size changes does yet. A window made on demand — ImGui panels dragged out
    into OS windows, the editor's own case — would be a declared-dynamic capability only the runtime
    provides. None is built; each is a compile error until it is.
  - **The same principle for what is not built**: an app holds no deployment facts. A network
    endpoint would be a declared name (`.server`) its host binds — from a config file, the command
    line, a test harness — never an address in app code.

## What an app is handed (`Context`)

- **A plain struct any host fills**, nothing in it the runtime's own type. **Every host builds it
  through `Context(declaration).init`**, which asserts that what was declared is there, so a host's
  mistake fails at the host, not as a panic in the app at its first `ctx.gpu()`. The runtime and the
  editor's play both build through it.
- **One shape for every app; the declaration decides which calls compile** (`ctx.gpu()`,
  `ctx.audio()`, `ctx.clipboard()`, `ctx.gamepads()`, `ctx.canvas(.map)` — each a compile error at the call when not
  declared). The field `audio()` reads is `mixer`, since a field and a method of one struct cannot
  share a name, as `gpu()` reads `device`.
  - **Not fields that turn `void` when not declared**: the type of `ctx.gpu` would then depend on a
    line elsewhere, which is too implicit.
  - **Not one opaque context.** A call through a vtable cannot tell which app it is in, so it can only
    fail at run time; and a `@compileError` behind a vtable entry fires when the table is built,
    whether the app calls it or not. A compile error at the wrong call needs the declaration where the
    call is compiled — in the type.
  - **`canvas` takes its name as a literal**, so an undeclared one gets that sentence rather than
    Zig's "no member" over the whole declaration printed out. A name chosen at run time, from
    `findCanvas`, picks its canvas through a `switch`.
- **Generic over the declaration, not the app, and never the platform `Config`.** The declaration is
  all it checks: two apps declaring the same things are handed the same type, and a test needs a
  declaration, not a fake app. A context that changed with the config would make the same game a
  different type under two configs differing in anything. A declaration is compile-time-known where an
  app writes it, as a container-level constant; a local one in a function is not, and cannot
  parameterize a context.
- **The name is the handle: `ctx.canvas(.main)`, `ctx.findCanvas(event)`.** No runtime id to store, no
  lookup that can fail, a name not declared is a compile error, a switch over canvases is exhaustive.
  `findCanvas` maps an event to its canvas by the canvas's `id`, which the runtime's events already
  carry and the editor rewrites into (`imgui.Viewport.mapEvent`).
- **`args` is the command line after the executable's name** — the runtime's from the process, and a
  host lending a hosted app its own (the editor lends the game what it was started with). What an
  argument means is the app's: the editor reads a project's directory from it.
- **`userConfigDir` is where an app keeps a user's settings**, computed by `paths.zig` from the
  environment the context carries: macOS's `$HOME/Library/Application Support/<app>` (other
  platforms' directories are the `vulkan-glfw` branch's). `paths.zig` is this module's, not
  `utils`': where an application keeps settings is platform policy about applications. Not beside the
  executable: a signed macOS bundle must not write into itself, and an install directory is a build
  product, not somewhere a user preference survives. Zig's std has no helper for it.

## The methods, and `check`

- `onInit`, `onDeinit`, `onUpdate`, and optionally `onRender` and `onEvent` (their signatures:
  `root.zig`). `on*` because something else drives every call — the runtime or a host.
- **`check(App)` names what an app gets wrong, with the signature it expected**; `validate` is the
  same as a compile error, and every host calls it, so a mismatch fails at the host's door rather than
  inside a generic. It requires the declaration, by a sentence, and refuses a canvas listed twice. Its
  tests run fake apps through it — harmless, since a check reads types and calls nothing.
- **Each callback names its error set**, exactly what it can return, as every public function does
  (root `CLAUDE.md`, Code practices) — `InitError`, `UpdateError`, `RenderError`, `EventError`,
  `ReloadError` by convention, the names `check`'s messages show. `Hosted` passes each on as it is:
  its `StartError`, `FeedError`, `TickError`, `RenderError` and `ReloadError` are the sets of the
  callbacks they call, so a host knows what its app can fail with. `check` accepts any error union: Zig
  gives no way to tell an inferred set from a named one.
- **`onRender` is handed `step_fraction`**: how far its frame lies past the last step, 0 up to 1, in
  steps. A host draws as often as its display shows frames, between steps as well as on them, so a
  frame draws the last step's state blended that far from the one before — a picture up to a step
  behind the newest, never a guess ahead of it. Not a time in seconds: the app's own step converts a
  fraction, and a blend needs nothing else. The engine's worlds blend by it (`src/engine/CLAUDE.md`);
  an app drawing on its own blends what it moves, or draws the last step whole.
- **`onUpdate` returns a `Request`** — `.quit`, or `.capture` — instead of calling `ctx.quit()`. A host
  intercepts a returned value with no setup: the runtime ends the program, the editor stops playing.
  - **A tagged union, its bare tags spelled as an enum's** (`return .quit`, `request == .quit`), so a
    request carrying something — a capture's path — is one more arm, not a second channel.
  - **`.capture` asks for the next frame presented on the app's first declared canvas**, written as a
    PNG: what a script driving a game, or an agent that cannot see its window, reviews. Not a call
    into the host: an app asks only through what it returns, so the editor intercepts a capture as it
    intercepts `.quit`. **The first canvas, not one named**: no app with two canvases has asked, and a
    name would be a second way to say which until one does — a field added then. **The next frame
    presented**, not the one being drawn: a step comes before its frame, and an app asking mid-step has
    drawn nothing yet. **The host copies the path when the step returns** (`capture.Captures`), so it
    may live in the app's state and be written over at its next step — a slice into the step's stack
    would be gone before the host read it, whatever the contract said.
  - **What every host does with a capture is `capture.zig`'s** — the paths kept, a readback in any
    8-bit RGBA order written as a PNG through `utils.png` (`writePng`), a capture that cannot be made a
    warning and the app running on — written once, as `Hosted` is. Reading the frame back is each
    host's: the runtime copies its window's surface, or run headless the offscreen target it gives the
    canvas instead (`src/runtime/CLAUDE.md`), the editor its viewport's target (`editor/CLAUDE.md`).
- **`onEvent` returns nothing.** A "handled" `bool` would serve a layer stack, and there is none
  (root `CLAUDE.md`, design principles). Routing events between the things an app composes is the
  app's job (`core.InputState.forwards`).
- **An app is initialized where it lives: `onInit(self: *App, …)`.** Not `onInit` returning the app
  by value for the host to copy: nothing in the app could then point into itself, and doing so anyway
  is undefined behavior with no error. `check` refuses that shape by name.
- **`Hosted.start` gives each field with a default its default before `onInit`**, and sets what it
  holds beside the app itself. The slot is otherwise undefined memory, and an `onInit` that sets
  fields one by one would leave a defaulted field it never names as garbage — a field the app's author
  believes set, which no compile error and no test of the app's own catches. Not a `check` refusing
  apps with defaults: that would name the trap and keep it. `Hosted`'s
  `"an app is initialized where it lives, and what it reads starts at its defaults"` and
  `"an app's fields hold their defaults when its onInit sets only some"` pin both.

## How something runs an app (`Hosted`)

- **The app, the input it reads, and the rule for clearing its edges — the part every host writes
  the same way.** The runtime runs every program's app through it; the editor runs its game through
  it. Generic over the app, so a host calls the app directly; there is no type erasure.
- **Edges are cleared after every step, whether the app updated or not** — `tick` updates and clears,
  `idle` only clears — after the app has read them and before the next events: `InputState`'s own
  "clear before the drain", since the next drain is the next frame's events. Skipping the clear while a
  host holds its app still fires a press made meanwhile on the resume; clearing before the update hides
  every press. It fails silently, so it is written once, here.
- **Pausing is the host's.** Only the editor holds its game still; it calls `idle` instead of `tick`,
  and draws it at a fraction of 1 — its last step whole, nothing blended toward it.
- **`feed` folds an event and hands it to `onEvent`**, so a hosted app hears what its host routes to
  it and nothing else.

## A game as a library (`library.zig`)

- **What lets the editor reload a game's code while it stays open**: the game built as a dynamic
  library, its one export `egg9_game` returning a `GameApi`. Only the editor loads one; a standalone or
  exported game is compiled into the runtime. A game is written the same either way.
- **The comptime contract stays inside the library.** A game is generic over its declaration —
  `Context(Game.declaration)`, `Hosted(Game)` — which a host loading any game cannot name. So
  `GameApi` carries the declaration's facts at run time — `audio` and `start_scene` among them, the
  view and the scene lent with the rest (`Lent.audio`, `Lent.start_scene`, refused as `MissingAudio`
  and `MissingStartScene` when absent, as the device is as `MissingDevice`) — the game's size and alignment for the host
  to allocate it (through the allocator's raw calls, since the alignment is a run-time value), and
  `Hosted`'s calls taking it as an opaque pointer, so a game played from a library runs exactly as one
  compiled in. The library builds the context from what the host lends and checks it.
- **It carries a description of the game's own components** (`GameApi.game_components`,
  `asset.game_components`): what an editor built without the game edits an entity's `game` component
  by — each component's fields, kinds and defaults. Made at compile time from the game's types by the
  engine (`engine.scene.GameComponents.describe`) in the library's generated root and handed to
  `exportGame` as data, since this contract names no engine; plain slices into the library, trusted
  within one fingerprint as the rest is. A game declares them as `Game.GameComponents`, beside its
  `declaration`; one declaring none is described as none (`build/CLAUDE.md`).
- **Trusted within one fingerprint; three things are each binary's own regardless.** Both binaries
  come from one compiler, target, mode and engine (the fingerprint, `build/CLAUDE.md`), so Zig's own
  layouts and calling convention match and everything `GameApi` passes is plain Zig. But:
  - **error values** are numbered per binary: an error the game returns goes back as its *name*
    (`null` for success) — the host only reports it — and one the host's interfaces return is
    translated by name in the library (`core.boundary`, set up by `install`);
  - **logging** is each binary's: a library's `logFn` is its own, so its root takes
    `library.std_options`, which forwards each line to the host's (`Host.log`) — the game's lines reach
    the editor's Log;
  - **`std.Io`'s** vtable returns error sets of its own, so the game's I/O is a `std.Io.Threaded` made
    in the library at `start`, never the host's. The allocator is the host's: it returns no errors.
- **A game's state can outlive its code** (`GameApi.state_layout`, `GameApi.reload`, the optional
  `onReload`). Its memory is the host's from the start — `GameApi.allocate` sizes the library's
  `Instance`, the game and its own I/O — so a host can hand that memory to a rebuilt library's calls and
  the game goes on where it was: the editor does, when the game it plays is rebuilt. Three conditions:
  - **The layout is the same**, by a hash over every type the state reaches (`state_layout.zig`), each
    by its shape — size, alignment, each field's name, offset and type — through pointers, slices,
    optionals, arrays and the element types std's byte-backed containers keep. **Not by telling the
    game's types apart by name and walking only those**: a file's struct is named for its file alone
    (`Game`), with no module, so a field of the game's own type would go unseen. Walking the
    engine's and std's types too — about 1500 on the examples' game library — costs about a second
    of its compile, with the types seen kept in an open-addressed table and numbers hashed as bytes;
    a list searched from the start and numbers printed as digits cost four times that.
  - **The old library stays loaded while the state lives**: a vtable, a literal or a function pointer
    in the state may point into it. Within one fingerprint the engine's and std's code is the same in
    both libraries, so only the game's own functions can differ — a function pointer the state keeps
    calls the old code until play starts again.
  - **The state is in the game's struct.** A library's globals are its own: a rebuilt library starts
    with fresh ones, so a game keeping state in a container-level `var` loses it on a reload.
  `onReload` is a callback only a reloading host calls, for what a game derives from its own code; the
  runtime never reloads. A layout the same but meaning something else — a field reused for another
  purpose — is not detected; a host offers a restart for that.
- Its tests run fake games: started in host memory, stepped, a request and an error carried back (the
  error as its name), a capture's path crossing as the game's own memory, and a start refused, by
  name, when the host lends no canvas the game declared, no audio it declared or no scene it starts on,
  and started on the view and the scene lent;
  two builds of one state, the second carrying on from the first's count and reloaded once, and a
  third, a field grown, of another layout.
