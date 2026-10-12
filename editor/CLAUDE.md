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
  `scene.Name` are used when present. By type, not name, so a game may call its transform `place`.
  This replaced `editorView`, a per-game function mapping a fat struct to what the editor draws: the
  component types *are* that mapping, and every game would have written the same one.
  - **Tilemaps are drawn, outlined and picked**: each map's quads are cached per entity and rebuilt
    only when its component or transform changes, so a bad tileset name is reported once (in the
    inspector) rather than logged every frame; its merged collider rectangles are outlined like any
    body; and it is picked anywhere in the rectangle it covers, empty cells included — it is one
    entity, and selecting it by its gaps would be a hunt for a tile.
  - **The editor holds a reference to each tilemap it draws** (`loaded_tilemaps`), and decides
    whether to load by that list, not by whether the asset is loaded. Loads are counted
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
- **Verified** (on the earlier `demo.json`; `level.json` was checked to round-trip through
  `Scene.save` byte for byte the same way, after each format change): an unmodified save is byte-identical to the file (the scene writer is
  deterministic and the file was normalised to its output), and changing one tint then saving diffs
  exactly that one line. Both were checked with a temporary patch that saved at startup.
- Not yet: undo/redo, an asset browser (new entities are copies of the selection, the only way to get
  a valid `SpriteRef` without one), multiple scenes, gizmos for dragging in the viewport.
