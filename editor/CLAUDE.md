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
- **An editor is built per game, because the authored entity type is Zig code.** The game hands the
  editor a module (`editor/build.zig`'s `Project.scene_module`) that the editor imports as
  `game_scene`. That module is the whole contract, and it must export:
  - `Entity` — the authored type a scene file holds;
  - `editorView(entity) View` — where `View` has `sprite: engine.SpriteRef`,
    `placement: engine.SpritePlacement` and `collider: ?engine.physics.Collider`. Read by field name,
    so a game defines its own `View` type;
  - `pixels_per_unit: f32` and `filter: engine.Gpu.Sampler.Filter` — the starting zoom and the
    texture filtering the game shows its art with. Required, not defaulted: when the sandbox moved to
    16 px pixel art, the editor's hardcoded 300 px per unit drew every tile 300 px wide and blurred
    it, and a default would have hidden that the editor had to be told.
  The sandbox's is `sandbox/src/scene_types.zig`. The game's registry is the editor's too, so the
  editor draws with the game's own atlases at the game's own scale. The alternative — an editor that
  opens any game's scenes without rebuilding — needs the authored type described as data, which is
  scene schema export, still a listed next step.
- **The scene is the single source of truth, redrawn every frame.** The inspector writes straight
  into `Scene`'s entities and the viewport resolves each one afresh, so an edit is on screen the frame
  it is made and there is no second copy to keep in step. Resolution failures (a sprite name typed
  half-way) skip that entity and show the error under the inspector rather than failing the frame.
- **The inspector is reflection, not hand-written UI** — `imgui_integration.inspector.editFields`,
  which walks the same types the scene serializer does. A field added to `Entity` is editable with no
  editor change.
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
  `Scene.save` byte for byte the same way): an unmodified save is byte-identical to the file (the scene writer is
  deterministic and the file was normalised to its output), and changing one tint then saving diffs
  exactly that one line. Both were checked with a temporary patch that saved at startup.
- Not yet: undo/redo, an asset browser (new entities are copies of the selection, the only way to get
  a valid `SpriteRef` without one), multiple scenes, gizmos for dragging in the viewport.
