# Design: the game as a hostable piece, separate from the app that hosts it

**Status: superseded 2026-10-18** by `docs/design/app-is-the-game.md`: the game became the app,
`engine.game` and the `shell` module went, and the editor hosts its game as an app
(`application.Hosted`). The problem below — the editor playing its game with the game's own logic —
is still the one being solved; the shape is not.

**Was:** **Status:** implemented (2026-10-12): `engine.game` with its default `Shell` (since moved to a
`shell` module of its own, above the engine and the `application` contract), the sandbox as
`Game` in a game module (once `Game(config)`; the config went with `Assets`'s genericity), and the editor's play mode. The rationale now lives beside the code
— `src/engine/CLAUDE.md` (`game/`), `editor/CLAUDE.md` (play), `src/core/CLAUDE.md` (counted asset
loads, `InputState` in `core`) and `src/imgui/CLAUDE.md` (`Gui.captures`, since folded into `core.InputState.forwards`); this file is the record of
the options weighed. How the "work this implies" questions were settled:

- **Input** — `InputState` moved into `core`, so a host folds its own filtered stream;
  `Input.setCursorMode` went.
- **Services** — a plain struct in `engine` (allocator, io, device, assets), never built from a
  `RuntimeContext`; quitting is `Request.quit` returned from `update`.
- **Scene** — lent to `init` as `*const`, read with `Scene.constQuery`; the editor lends a save→parse
  round trip so play walks entities in the file's order.
- **Assets** — the asset manager counts loads.
- **Camera** — the game's own during play; detaching to the editor's is not done.
- **Build contract** — the editor imports the whole game module (`Project.game_module`).
- **Name** — `engine.game`, plain verbs, checked formally by `game.validate`.
- **The shell** — `engine.game.Shell` then, the `shell` module now; a provided default; the sandbox's program is one instance of it.

Written at commit `5970525`, before any of it.

## The problem

The editor cannot play the scene it is editing with the game's own code.

- **The game is welded to its app.** `sandbox/src/Application.zig` is the game and the program at
  once. Its `onInit` creates its own window, surface and `Renderer2D`, loads `level.json` from the
  *built asset*, and builds the live world. Its `onUpdate`/`onEvent`/`onRender` read input from
  `RuntimeContext` and present to its own surface.
- **So the editor cannot host it.** Calling those hooks from the editor would open a second window
  running the last *saved* scene, not the edits on screen.
- **The earlier editor plan worked around this.** Its play mode built a `physics.World` from the
  scene's `body` components and stepped it, with no game logic at all: no player, no coins, no saw.

## Options considered

1. **Play in a separate process** (Godot's approach): save, then launch `Sandbox` with a flag naming
   the scene source.
   - For: nearly free, and a game crash cannot take the editor down.
   - Against: it cannot run inside the editor's viewport. Pause, single-step and inspecting live
     state need a protocol between the two processes. You must save before every play.
   - Verdict: still worth adding as a "Run standalone" button. It is not the play mode.
2. **The runtime takes over the game's execution** (Unity/Unreal): the engine owns the window, the
   world and the game objects, and the game becomes callbacks inside that.
   - Rejected: it contradicts the design principles in the root `CLAUDE.md` (explicit ownership, no
     engine-wide world or scene graph, the runtime owns the loop only).
3. **Split the game from its shell. Chosen; the user's view is "basically no compromise".**

## The chosen shape

**The game** is the game's logic over a world it builds from a scene.
- It gets **services** (assets, the device, time), an **input view**, and an **output to draw
  into**. It never creates a window or quits the process.
- Rough interface, to be designed properly:
  - `init(allocator, services, scene: *const Scene(Components)) !Game`
  - `update(input, dt) !void`
  - `render(frame, output: RenderTarget) !void`
  - `deinit()`
  - possibly `event(...)` for discrete input
- It owns its `Renderer2D` (or receives one) and renders to whatever output it is handed.
  `Renderer2D.render(frame, camera, output)` already sizes itself from its output, so this part
  works today.

**The shell** is a thin `Application` (what the runtime calls).
- It creates the window and surface, loads the scene asset, hosts the game, feeds it the real input,
  renders it to the surface, and forwards resizes to the surface (the runtime does that now, for every
  app).
- `Sandbox` becomes exactly this.

**The editor** hosts the same game type. It is already built per game (`editor/build.zig`'s
`Project`), so this extends that contract rather than inventing one.
- **Play** hands the game the editor's in-memory scene, a copy, so unsaved edits play.
- **Rendering:** the game draws into the editor's viewport, a sampled offscreen target shown with
  `ig.image`. The viewport window was already planned; see "Relation to the editor round" below.
- **Pause and step:** the editor decides when to call `update`, so they come for free.
- **Stop:** `deinit` drops all game state. Ownership is explicit and nothing is global, so there is
  nothing to reset by hand. The authored scene was never touched.
- **Input:** passed through only while the viewport is focused or hovered, with the cursor mapped
  into viewport coordinates.

**What does *not* change:**
- **The runtime still owns only the loop.**
- **"Apps own their window" is not reversed.** The shell owns it; the game simply stops pretending to
  be the app.

## Work this implies

1. **Input as an argument.** Today the game reads `ctx.input()`. The game should take an `Input`
   (`engine.Input` is `core.Input`) from its host, so the editor can filter it or substitute its
   own. Check how `Input` is built (`src/core/`) and whether a host can construct a filtered one, or
   whether it needs to become an interface.
2. **A services bundle narrower than `RuntimeContext`.** Assets, `Gpu.Context`, the allocator and
   `io` — but no window system, so the game cannot open windows or quit. Quitting becomes a request
   returned to the host. Decide whether this is a new `core`/`engine` type, and how it relates to
   root `CLAUDE.md` priority 4 (move `Application`/`RuntimeContext` from `core` to `runtime`).
3. **Scene by value.** The game takes a `Scene(Components)`, and the shell does the
   `Scene.loadAsset`. This splits today's `onInit` in two: the shell part (window, surface, scene
   load) and the game part (atlases, physics world, live entities, camera).
4. **Asset ownership while hosted.** The editor and the game both load atlases through their own
   `AtlasSet`s. `Assets` has no refcount (`src/core/CLAUDE.md`), so a game's `deinit` unloading an
   atlas the editor still draws with is a real hazard. Decide: a refcount in the asset manager,
   sharing one `AtlasSet`, or the game borrowing the host's.
5. **The camera.** The game has its own (`camera.Follow` on the player). In the editor's viewport
   during play, show the game's camera, perhaps with an option to detach to the editor camera.
6. **The build contract.** `editor/build.zig`'s `Project` today takes `scene_module`, the
   components and the art scale (`sandbox/src/scene_types.zig`). It grows to a game module exporting
   the game type, as well as or including the components. Keep `scene_types.zig` importable on its
   own if possible.
7. **A name for the interface.** Avoid the `on*` prefix: it is reserved for callbacks the runtime
   invokes via `application.reflect` (root `CLAUDE.md`). The host calls the game directly,
   so plain verbs. Decide whether the engine defines the interface formally, as a comptime-checked
   method set like `reflect.zig` does for `Application`, or just by convention.
8. **The sandbox stays the feature test bed** (`sandbox/CLAUDE.md`): the shell should be tiny, and
   anything it needs that is plumbing is a missing engine API.

## Relation to the editor round (still pending)

This comes **first** in the editor round. The round was planned on fat-struct entities and is to be
re-planned on components (now done). Its other parts, from the earlier plan:

- **A scene viewport window:**
  - the scene renders into a dockable ImGui window through a sampled offscreen target;
  - `Gui` needs to show an offscreen target, resolving its frame slot at draw time through
    `CommandBuffer.offscreenTextureIndex`, golden-tested at depth 3 with a decoy;
  - `Gui.Desc.clear_color`;
  - input mapped through the image rect.
  - The hosted game renders here during play.
- **Undo/redo:**
  - snapshots of `Scene.Entity` values, which are plain data;
  - inspector edits coalesced per widget activation.
- **Multi-select, a clipboard and keys:**
  - box select;
  - the clipboard as a scene JSON fragment, pasted with fresh uuids;
  - shortcuts.
- **A grid and snapping.**
- **An unsaved-changes guard and a saved ImGui layout.**
- **ImGuizmo gizmos per component** (`Transform`):
  - a pinned dependency, a C shim, hand-written externs;
  - orthographic view-projection from the camera.
- **A sprite/atlas browser with drag-and-drop**, and inspector overrides by type (`SpriteRef`,
  asset handles).
- **A tile brush for `Tilemap`:**
  - it writes `tilemap` assets through `asset.tilemap.write`, one row per line;
  - the editor needs each asset's source path from the registry.
- **Play mode:** now the hosted game, as above, replacing the physics-only preview.

After the editor round comes the physics list:
- raycasts and shape casts;
- crush reporting;
- interpolating rendered positions between fixed steps (needs a runtime accumulator loop);
- rotation under dynamics (contact points, inertia).

## Current state worth knowing

- **Authored entities are components:** `engine.scene.Scene(Components)`, format version 2. The
  engine components are:
  - `scene.Transform` and `scene.Name`;
  - `engine.renderer2d.sprite.Sprite`;
  - `physics.BodyDesc`;
  - `renderer2d.tilemap.Tilemap` and `physics.tilemap.TilemapCollider`, whose cells are in a
    `tilemap` asset.

  The editor finds them by type. The sandbox's `Components` add `role` and `spin`. See
  `src/engine/CLAUDE.md`'s `scene/` and tilemaps sections.
- **The live world is the game's fat struct**, `Sprite` in `sandbox/src/Application.zig`, in an
  `EntityStore` (now `SlotMap(.entity, …)`), built by querying the scene.
- **`Renderer2D` takes its output per frame.** Every sampled offscreen target has global bindless
  indices, one per frame slot.
