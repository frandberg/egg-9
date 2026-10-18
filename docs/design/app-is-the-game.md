# Design: the app is the game — apps declare what they need, hosts provide it

**Status:** implemented 2026-10-18 (commits `ee4eed0`, `4c83f52`). It supersedes
`docs/design/applet-rename.md`, whose rename it made unnecessary, and replaces the split recorded in
`docs/design/game-shell.md`. The rationale now lives beside the code — `src/application/CLAUDE.md`
(the contract), `src/runtime/CLAUDE.md` (canvases made by the runtime), `src/core/CLAUDE.md`
(`Canvas`, `Clipboard`), `src/imgui/CLAUDE.md` (`Viewport` as a canvas) and `editor/CLAUDE.md`
(play). This file is the record of how it was decided and what was weighed.

**Since:** an app's `Output` enum and `needs` became one written-out `Declaration`, `Output` became
`Canvas`, and the context `Context(declaration)`, built by every host through `Context.init`; a
window's title and size moved to the program (`Desc.windows`). The names below are the ones of the
time.

## Why

A program built on egg-9 was two concepts, and users think of it as one:

- **The `Application`** (`src/application/`) was what the runtime ran. It was handed a
  `RuntimeContext`, created its own window and surface, and drew to them.
- **The game** (`engine.game`) was what a host ran. It was handed `Services`, an `Input` and an output,
  and never saw a window.
- **`shell.Shell`** was the glue: an `Application` that made the window and hosted one game.

The split existed so the editor could play its game (`game-shell.md`), but it put a layer between
every project and the runtime, and that layer needed a name nobody liked. "Game" was too narrow for a
real-time application engine; `applet`, the best of a poor list, was planned and then questioned.

The question turned out to be about the architecture, not the word. Settled with the user:

- **The app is the game, and the editor is just another app built on the engine.** It hosts a game
  app by calling that app's callbacks itself.
- **Apps declare what they need; whoever runs them provides it.** An app never creates a window or a
  surface. It declares outputs; the runtime makes each a window with a surface, the editor makes each
  a panel of its UI, a test could make each a readable target.
- **Apps still use what they declared** — its size, its scale, the cursor over it, the clipboard —
  just not its lifecycle.
- **An app refers to what it declared by name, and the name is the handle.**
- **Deployment facts are bound by the host, never held by the app.** Discussed for network endpoints,
  which do not exist yet: the app would name an endpoint (`.server`), and the address would come from
  a deployment config file, the command line or a test harness — so testing against localhost changes
  no app code. Addresses discovered at run time (typed by a player, from a server list) are the app's
  data and reach it through routes a host already controls.
- **An app loads its own scenes.** A scene is an asset; the editor serving its edits is the editor's
  problem, not the contract's.

## The shape, as built

- **Declared on the app's own type**, so every host can read it:
  ```zig
  pub const Output = enum { main };
  pub const needs: application.Needs(@This()) = .{
      .outputs = .{ .main = .{ .size = .{ .width = 960, .height = 540 }, .title = "sandbox" } },
  };
  ```
  `Needs` also says whether the app takes the device (`gpu`), its `time_step`, and what closing means
  (`on_close`: `.quit`, or `.ask` to hear `window_quit` and decide).
- **The program's `Desc` is only the app and its platform** — window system, GPU backend, tuning.
  Those are the program's choice; the same game runs on the editor's.
- **`application.Context(App)`** is a plain struct any host fills: allocator, io, the device, the
  assets, the clipboard, the outputs and the environment (for `userConfigDir`). Generic over the
  app's own declarations, never the platform `Config`.
- **Handles are enum tags**: `ctx.output(.main)`, `ctx.outputOf(event)`. Nothing to store, nothing to
  look up that can fail, a typo is a compile error, a `switch` over outputs is exhaustive, and the same
  tags mean the same things under every host.
- **`core.WindowSystem.Output`** is an output as its host provides it — target (asked per frame),
  sizes, scale, cursor, and an `id` the events for it carry. An interface: the runtime implements it
  over a window and surface, `imgui.Viewport` over a panel. **`Clipboard`** is a view, since there is
  one clipboard.
- **`onUpdate(input, time_step) !Request`**, `onRender(frame)`, optional `onEvent(event)`. `view_size`
  went: an app asks its output.
- **`application.Hosted(App)`** is an app as something runs it: the app, its input fold and the rule
  for clearing edges. The runtime runs every app through it; the editor runs its game through it.
- **The runtime is generic over the app**, so the function-pointer `Application(config)` and
  `reflect`'s thunks went: it calls the app directly. `application.check`/`validate` name what an app
  gets wrong with a sentence, as `engine.game.check` did.

## Rejected

- **`applet`, and the other names for the hosted piece** (`app`, `program`, `sim`, `guest`, `sketch`,
  `activity`, `client`, `cart`, `plugin`). Each was weighed in `applet-rename.md` and here; none was
  needed once the piece became the app.
- **Apps owning their window, with the editor faking a `RuntimeContext` for its game.** The obvious
  first reading of "the app is the game". It fails because the editor could not build what the
  runtime hands an app — a context holding the runtime's services and a window the game would create.
  The contract had to become something any host can fill.
- **Forbidding window creation outright.** Kept as the rule for now — an app's windows are its
  declared outputs — but recognised as narrower than the principle, which is that creation goes
  through the host. The real case is the editor's own: ImGui panels dragged out into OS windows.
  That would be a declared-dynamic capability ("windows on demand") only the runtime provides. Not
  built.
- **The app calling `connect(address)`.** Puts a deployment fact in app code, so pointing a test at
  localhost means editing it. Endpoints are declared names a host binds.
- **A declared start scene the host binds** (`Needs.start_scene`, with the editor binding the scene
  being edited). It worked, but the user's view: a scene is an asset, and an app loads its own. The
  editor serves its edits under the scene's own handle instead (`editor/src/play/ServedScene.zig`),
  and a scene the game does not load plays as built — recorded as the editor's limit.
- **`ctx.quit()`.** A returned `Request` is intercepted by a host with no setup; the editor turns the
  game's `.quit` into stopping play.

## Limits, recorded

- `window_quit` names no window, so closing any output's window closes the program.
- One `InputState` folds every output's events; the cursor position is the last-reporting output's.
- A captured cursor in an editor panel is hidden, not locked: the UI around it still needs the pointer.
- Fullscreen and title changes: none until wanted, and then as methods on the output.
- Windows on demand and endpoints: not built.

## Checked

- The sandbox's 120-frame body probe, byte-identical before and after, camera included, the program
  ending through the game's own `.quit`.
- Editor probes: play; an unsaved delete reaching the game (15 bodies, then 14); stop; the close
  guard asking while the scene is dirty and quitting once it is clean.
- A temporary second output on the sandbox game: two windows under the runtime (960×540 and 320×240,
  distinct ids); two outputs in the editor, the second in its own panel with a target. It found that
  the panels' loop had to be `inline`, and that a panel needs the declared size as its first size.
- Each new test inverted once: `Hosted`'s two edge rules, `outputOf`, `check`'s `on_close` rule,
  `ServedScene`'s routing both ways, `Catalog.findBySource`, `Viewport.mapEvent`.

## Addendum, 2026-10-18: canvases, an explicit declaration, windows on the program

Three parts of the shape above were reversed the same day, on the user's reading of the sandbox:

- **`Output` is `Canvas`.** "The output of the application" did not say it was a place to draw that
  has a size and takes input; a canvas does, and, like an HTML canvas, leaves the title and layout to
  what holds it.
- **The app's own `Output` enum is gone; canvases are enum literals in the declaration**
  (`.canvases = &.{.main}`), and the engine makes the enum. Keying the runtime's and the editor's
  tables by a type the app invented made using the engine non-obvious; strings would have lost the
  compile errors, and literals keep them.
- **`needs` is `declaration`, with no defaults** — GPU, step and close behaviour written out by every
  app rather than assumed.
- **Window specs are the program's** (`application.Desc(App).windows`), not the app's: a title and a
  size describe one way of running the app. The editor opens a game's extra canvases at its own size.

The rationale lives in `src/application/CLAUDE.md`.
