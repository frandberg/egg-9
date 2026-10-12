# editor/

The scene editor: a separate app, like `sandbox/`, built on `imgui_integration` (`src/imgui/`). The
root `CLAUDE.md` holds the build and smoke-test commands; `src/imgui/CLAUDE.md` holds the ImGui
integration's rules.

- `zig build editor` runs it; `zig build install` installs `zig-out/bin/Editor`. Smoke-test the
  installed binary with the same interrupt-within-seconds rule as the sandbox.
- **It edits the scene *source* file and saves back to it.** The path is baked in at build time
  (`-DEditorScene=…`, default `sandbox/assets/scenes/level.json`, made absolute so the binary finds it
  from wherever it runs). Loading the built artifact through `Assets` would edit a copy in the build
  cache; the next `zig build` turns the saved source into the artifact the game loads.
- **An editor is built per game, because the game's components and logic are Zig code.** The game
  hands the editor its module (`editor/build.zig`'s `Project.game_module`), which the editor imports
  as `game`. That module is the whole contract, and it must export:
  - `Game` — the function from a `Config` to the game type, as `engine.game` defines one. The editor
    instantiates it with its own config and checks it with `engine.game.validate`, so a game that
    cannot be hosted fails with a sentence naming what it lacks. `Game(config).Components` is what the
    editor edits — the components a scene entity may have, as `engine.scene.Scene` takes them;
  - `world_per_pixel: f32` — the game's art scale, so sprites and tiles are drawn at its size;
  - `pixels_per_unit: f32` and `filter: engine.Gpu.Sampler.Filter` — the starting zoom and the
    texture filtering the game shows its art with. Required, not defaulted: when the sandbox moved to
    16 px pixel art, the editor's hardcoded 300 px per unit drew every tile 300 px wide and blurred
    it, and a default would have hidden that the editor had to be told.
  The sandbox's is `sandbox/src/game/root.zig`. It used to be only the components module
  (`game_scene`); the editor takes the whole game now, so it can play the scene with the game's own
  logic.
- **The editor knows the engine's components by type, among whatever the game declares.**
  `engine.scene.Transform` and `engine.Sprite` are required — a compile error names the missing one,
  since without them there is nothing to show — and `physics.BodyDesc`, `engine.Tilemap` and
  `scene.Name` are used when present. By type, not name, so a game may call its transform `place`
  (`engine.scene.componentOfType`).
  This replaced `editorView`, a per-game function mapping a fat struct to what the editor draws: the
  component types *are* that mapping, and every game would have written the same one.
  - **Tilemaps are drawn, outlined and picked**: each map's quads are cached per entity and rebuilt
    only when its component or transform changes, so a bad tileset name is reported once (in the
    inspector) rather than logged every frame; its merged collider rectangles are outlined like any
    body; and it is picked anywhere in the rectangle it covers, empty cells included — it is one
    entity, and selecting it by its gaps would be a hunt for a tile.
  - **The editor holds a reference to each tilemap it draws** (an `engine.TilemapSet`), and decides
    whether to load by what it holds, not by whether the asset is loaded. Loads are counted
    (`src/core/CLAUDE.md`): a tilemap a hosted game loaded is gone when the game unloads it, so
    "already loaded" was never the editor's to rely on. The game's registry is the editor's too, so the
  editor draws with the game's own atlases at the game's own scale. The alternative — an editor that
  opens any game's scenes without rebuilding — needs the authored type described as data, which is
  scene schema export, still a listed next step.
- **The scene is the single source of truth, redrawn every frame.** The inspector writes straight
  into `Scene`'s entities and the viewport resolves each one afresh, so an edit is on screen the frame
  it is made and there is no second copy to keep in step. Resolution failures (a sprite name typed
  half-way) skip that entity and show the error under the inspector rather than failing the frame.
- **The inspector is reflection, not hand-written UI** — one collapsing header per component the
  entity has, each through `imgui_integration.inspector.editFields`, which walks the same types the
  scene serializer does. Closing a header removes the component; "Add component" lists the absent ones
  and fills a new one with `inspector.defaultValue`. A component or field the game adds is editable
  with no editor change, and a `Color` gets a picker because of its type.
- **Entities are listed by their `name` component**, or by uuid when they have none. "New" makes an
  empty entity; "Duplicate" copies the selection's whole `Scene.Entity`.
- **Picking is against the drawn rectangle, nearest `z` wins.** Every entity is drawn, not every one
  collides, so colliders are the wrong thing to click. Smallest `z` is what is on top, since the
  renderer draws farthest first. The cursor arrives in screen coordinates and is scaled to pixels by
  the framebuffer scale before `Orthographic.screenToWorld`; selection and collider outlines go the
  other way through `worldToScreen`, drawn on ImGui's background draw list.
- **It owns its window, surface and `Renderer2D`**, as the sandbox does, and ImGui draws to the same
  surface after the renderer. Picking and overlays convert through the window's framebuffer size,
  which is the size the renderer draws at.
- **Camera controls belong to ImGui while it wants input.** `PanZoom` runs only when neither
  `Gui.wantsKeyboard` nor `Gui.wantsMouse` — typing "w" in a field must not pan the view.
- **Play runs the game on the scene being edited, unsaved edits included** — the game's own type
  (`Game(config)`, from the `game` module), hosted the way `engine.game.Shell` hosts it alone. Play
  menu, or F5 to play and stop, F6 to pause and resume, F10 to step once while paused; Escape in the
  game stops it, because the game asks (`Request.quit`) and the editor decides what that means. Design:
  `docs/design/game-shell.md`; it replaced an earlier plan for a physics-only preview with no game
  logic at all.
  - **The game is handed a save→parse round trip of the scene (`Scene.canonicalCopy`), not the
    scene.** A standalone run loads
    a saved file, which walks entities in uuid order; the editor's own scene walks them in the order
    they were added, new ones last. The game creates live entities in walk order and the sprite pass
    breaks depth ties by it, so a copy of the in-memory scene could stack two equal-depth sprites one
    way in play and the other in the shipped game. The round trip also refuses a scene that could not
    be saved, with the save's diagnostics in the status line. The game borrows the copy for `init`
    only (`*const`); the authored scene is never the game's to touch.
  - **Pause and step are not calling `update`.** The editor owns the loop the game runs in, so
    there is nothing to add to the game for either.
  - **Stop is `deinit`.** Ownership is explicit and nothing is global, so there is no state to reset
    by hand. The assets the game loaded are counted (`src/core/CLAUDE.md`), so its atlases going do
    not take the editor's with them — checked by playing, stopping, playing and stopping again with a
    probe counting the editor's sprites whose atlas was still resident: 30 of 30 each time, and 0 of
    30 with the count disabled, which also lost the editor's tilemap on the second Play.
  - **Starting and stopping are applied at the top of `onUpdate`, never where they are asked for.**
    The menu is built in `onRender`, mid-recording; stopping there would destroy the game's renderer
    while the frame being recorded still uses it, since `destroy*` waits only for submitted work.
    `onUpdate` is between frames. A failed `update` stops play at once; a failed `render` asks for a
    stop at the next `onUpdate`.
  - **The game reads its own `InputState`**, fed every event `Gui.captures` lets through — so keys
    typed into the inspector never reach it, and a key released over a panel still comes up. Its edges
    are cleared at the end of every `onUpdate`, paused or not: after the game has read them and before
    the next frame's events, which is the runtime's "before the next drain" by another route.
  - **Play clears ImGui's focus.** With keyboard navigation on, a focused panel keeps every key, and
    `EndMainMenuBar` re-focuses one; without clearing it, choosing Play from the menu gave the game no
    keys until the scene was clicked. The play shortcuts are routed globally so they work while the
    game has the keyboard — the game sees them too, and ignores them.
  - **The game draws itself, through its own camera, to the area behind the panels**, where the edit
    view draws; overlays and picking are off while it plays, and clicks are the game's. The panels stay
    editable on the authored scene, and edits apply at the next Play. When the viewport window lands
    (a planned part of the editor round), play moves into it, and the cursor has to be mapped through
    the image rect — today the game's output is the whole surface, so window coordinates are its own.
  - **Limits.** Only the scene's components play unsaved; an asset edit (a future tile brush's cells)
    reaches play after a rebuild, since the game loads built artifacts. Two `Renderer2D`s are live
    while playing, each with full-size scene images per frame in flight (about 150 MB extra at
    2560×1600 and three frames). Stop stalls once, destroying the game's renderer and background
    textures, which is affordable for a button press. Detaching the view to the editor's camera
    during play is not done.
  - **Checked** by a temporary patch that played at startup, stopped, played and stopped again, and
    played a scene with a sprite renamed to one the atlas lacks — `cannot play: UnknownAtlasSprite` in
    the status line, and a clean Play once the name was restored — with no validation errors and no
    leaks reported at exit. Pause, step and the keyboard hand-over are checked by hand.
- **Verified** (on the earlier `demo.json`; `level.json` was checked to round-trip through
  `Scene.save` byte for byte the same way, after each format change): an unmodified save is byte-identical to the file (the scene writer is
  deterministic and the file was normalised to its output), and changing one tint then saving diffs
  exactly that one line. Both were checked with a temporary patch that saved at startup.
- Not yet: undo/redo, an asset browser (new entities are copies of the selection, the only way to get
  a valid `SpriteRef` without one), multiple scenes, gizmos for dragging in the viewport, a viewport
  window (play moves into it), and a "Run standalone" button launching the shell as its own process.
