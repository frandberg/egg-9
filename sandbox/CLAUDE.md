# sandbox/

The sample app used to exercise engine features, and its own build. The root `CLAUDE.md` holds the
build and smoke-test commands; `src/core/CLAUDE.md` holds the `Application` interface this
implements.

- **`sandbox/build.zig`** — the example's own build, beside the code it builds. Every
  sandbox-specific value lives here and nowhere else: the registry/source paths, the bundle config,
  the `"Sandbox"` name, `SBInstallKind`. If one of those appears under
  `build/`, it is in the wrong file.
- **`sandbox/`** — a concrete `Application` (`sandbox/src/Application.zig`) declaring its
  `config` (an `engine.application.Config` value) and implementing `onInit`/`onDeinit`/`onUpdate`/`onEvent`/`onRender` (the method set
  `src/core/application/reflect.zig` expects — `onInit`/`onDeinit` are required unconditionally,
  `onEvent`/`onRender` only when the corresponding service is enabled). `root.zig` wraps it as
  `app_desc` for the runtime to consume. Game/scene data (camera, view, live world) lives here, owned
  by the app. The asset *manager* does not: the app names assets by uuid and gets them from
  `ctx.assets()`.
  - **`sandbox/assets/` is the asset tree with `registry.json` at its root**, which is what makes
    the registry's own directory the single anchor for every `source_path` — see
    `src/assets/CLAUDE.md`. The entries:
    - `platformer` (atlas) and `bg_sky`/`bg_hills_far`/`bg_hills_near` (textures) are the art,
      **generated** by `sandbox/tools/art.zig` — see below.
    - `level` is the scene.
    - `test_alpha.png` is RGBA with a left-to-right alpha ramp, so blending is *observable*;
      `test_texture.png` is opaque. Nothing draws either now; they keep the texture pipeline's
      artifact path exercised by the build.
    - `triangle_vert`/`triangle_frag` are the only shader-kind assets, kept for the same reason
      though nothing loads them at run time.
    - Every one declares `color_space: srgb`. That is not a default; see `src/runtime/CLAUDE.md` for
      why `linear` silently washes colour art out, and why `add` echoes the field it wrote.
  - **The art is drawn from code: `zig build sandbox-art`.** `sandbox/tools/art.zig` writes the
    atlas PNG and its Aseprite-array JSON, and the three background PNGs, through `zigimg`. Its
    "noise" is a hash of the coordinates, so a re-run is byte-identical — checked by hashing before
    and after — and a change to the art is a diff of that file. It is placeholder art: a real
    export with the same frame names drops in with no other change.
    - **Opt-in**, like `asset-reg`, because it writes committed sources. It never touches the
      registry or a scene; registering a new frame's atlas is still `asset-reg`.
    - **16 px cells on a 20 px grid, edges extruded 2 px into the gaps.** Nearest filtering at a
      fractional camera position can sample one texel past a quad's edge; without extrusion that is
      the neighbouring sprite, a seam between ground tiles.
    - `pixel` is one white texel, stretched by the contact markers.
    - The old `test_atlas` (48 px shapes) and `demo.json` went when the level replaced them; the
      checks they carried moved into the level, listed below. Rotated and trimmed frames are still
      covered by `src/core/assets/frame_shapes_test_atlas.json`.
- **The sandbox is the engine's feature test bed, and its app code is only engine calls plus game
  logic.** Every new engine feature gets exercised here, through the same public surface a game
  would use. Anything an app would otherwise write as plumbing — the window/surface/target/renderer
  chain, atlas ownership, sprite resolution, scene loading, camera control — belongs in the engine,
  and this file's `Application.zig` is the check: if a feature needs scaffolding here, the engine is
  missing an API. It went from 398 lines to 125 (before physics was added to it) when a window helper, `AtlasSet`, `SpriteRef`,
  `Scene.loadAsset`, `camera.PanZoom` and `time.seconds` arrived, and the first frame's quads
  (transform, source rect, rotation flag, tint) were diffed identical against the version it
  replaced.
  - **The stress path is gone.** It generated N quads per frame to measure `BatchRenderer`, behind a
    `TEMPORARY` constant that was 0. A benchmark is not a feature test, and the numbers it produced
    are recorded in `src/engine/CLAUDE.md`; re-measuring means writing a benchmark, not reviving a
    switch in the sample app.
- **`src/scene_types.zig` holds the authored type and is also the editor's view of the game.** Two
  programs read it — the sandbox, by relative import, and the editor, as the `game_scene` module
  `sandbox/build.zig` returns — so it imports only `egg-9`. It exports `Entity`, `world_per_pixel`,
  `pixels_per_unit`, `filter`, `placement` and `editorView`; the editor contract in
  `editor/CLAUDE.md` is `Entity`, `editorView`, `pixels_per_unit` and `filter`.
- **Scale: 16 art pixels to a world unit, 48 screen pixels to a world unit, nearest filtering.** A
  tile is one unit, so the level sits on a whole-number grid, and three screen pixels per art pixel
  is a whole multiple, so pixels stay square at the starting zoom. Zooming is allowed and goes
  uneven — mipmaps (a listed priority) are what would make zoomed-out art clean.
- **It owns its window, surface and `Renderer2D` directly** (`onInit`), renders to
  `.{ .surface = surface }` each frame, and forwards its window's resize to the surface
  (`gpu.resizeSurface`, in `onEvent`); the renderer sizes itself from its output.
- **The background is three `Renderer2D` background layers**, loaded in `onInit` and resolved every frame:
  a sky that barely moves and stops at the horizon, and two hill bands at a quarter and half the
  camera's speed. The scene clear is the sky's own top colour in linear space, so the sky has no
  visible top edge. Running through the level, with the camera following, is the parallax check.
- **The scene is data: `assets/scenes/level.json`, loaded in `onInit` by game code.** `SceneSprite`
  is the *authored* type the file holds — position, a `SpriteRef` (atlas + sprite *name*), tint,
  spin speed, collider, body kind, sensor, one-way, role — and `Sprite` is the *live* type the frame works on: a resolved
  `Renderer2D.Quad` plus the spin. `onInit` loads the scene with `Scene.loadAsset`, resolves each
  `SpriteRef` through an `AtlasSet` (which loads each atlas once and unloads them all in
  `onDeinit`), and creates the live sprite in an `engine.EntityStore`. It is the full example of the
  authored → live pattern described in `src/engine/CLAUDE.md`.
  - **No `onSceneLoad` callback, deliberately.** The game asks for the scene and has it on the next
    line, because `loadScene` is synchronous; a callback fired from inside that call would hand back
    what the game just asked for. A load callback belongs with *asynchronous* scene requests, where
    only the runtime knows when a load finishes — see the root `CLAUDE.md`.
  - **Sprites are named, not indexed** — `SpriteRef` holds the name, which survives the atlas being
    re-exported in another order.
  - **One spawn pass**, because no sprite refers to another. The two-pass recipe in
    `src/engine/scene/scene_test.zig` is what to copy the day one does.
  - **`level.json` is in exactly the shape `Scene.save` produces** — every field present,
    `null`/`false` explicit, sorted by uuid, no trailing newline — so an editor's first save is a
    no-op diff. It was written once by a throwaway script and checked by a temporary patch that
    parsed and re-saved it at startup: byte-identical. Edit it with the editor from here on.
- **What the level's entities are for** — JSON has nowhere to say it, and several are fixtures, not
  decoration. All are on the one `platformer` page, so the whole level is one bound texture and one
  draw.
  - **Ground, platforms, crates**: terrain at `z = 0.5`, with box colliders on the ground tops,
    platforms (offset to the plank) and crates. The ground fill below has none, which keeps
    `collider: null` exercised in the file. The gap at x = 4..5 holds the saw.
  - **The two `bush`es at x = -1 and -0.25, *equal* `z = 0.6`, overlapping on purpose.** `.less`
    would reject the second and make it vanish in the overlap; `.less_or_equal` lets it paint over.
    The tie-break is creation order, which is the scene's **uuid order** — the right bush's uuid was
    chosen to sort after the left's, so the right bush must be in front. Give either a new uuid and
    check the pair still overlaps the same way.
  - **`glow` behind each of the first three coins** (`z = 0.45` against the coin's `0.4`, tint alpha
    0.75): blending. The glow is a soft alpha falloff, so the background shows through it and the
    coin composites over it; a hard-edged square there would mean blending never reached the
    pipeline, and a glow *over* the coin would mean the depth sort did not.
  - **The tinted `crate` at x = 9**: the multiply against the sampled texel, visible against its
    untinted neighbours.
  - **`grass_front` at `z = 0.1`, in front of the player (`0.3`)**: back-to-front order. The player
    starts in it, feet hidden; walking out shows them.
  - **The `saw`, spinning at 3 rad/s with a box collider**: its contacts exercise a *rotating* box
    against the player's circle, and the normal bar visibly turns with it. Without something
    animated, the quad buffer receives identical bytes every frame, which is what once made a
    single-buffered write race invisible.
- **It plays as a platformer: arrows or A/D run, Space/Up/W jumps, Down + jump drops through a
  plank, the scroll wheel zooms, F1 shows contacts, `[` / `]` halve and double the physics sub-steps
  (logged).** The authored type carries the physics —
  `collider`, `body` (kind), `sensor`, `one_way` — and a `role`: `player`, `coin`, `hazard` or
  `scenery`. The physics fields say how a thing moves; the role says what touching it does, which is
  game logic in `handleContacts`.
  - **The player is kinematic and its movement is game code** over one engine call,
    `moveAndSlide`: acceleration on the ground and less in the air, gravity applied by the game,
    **coyote time** and a **jump buffer** (0.1 s each — the grace frames that make jumps feel fair),
    a variable jump height (releasing cuts upward speed), and down + jump setting `pass_one_way` for
    0.2 s. This is the split the engine is built around: the world says where the player can go and
    whether it landed; how a jump feels is the game's.
  - **Crates are dynamic**: they fall and stack, can be stood on without moving, and are pushed by
    walking or jumping into their side. **Coins** are sensors, collected on touch
    (body and sprite removed after the contact loop, never during it). **The saw** is a kinematic
    sensor whose spin turns its box collider; touching it, or falling out of the level, respawns.
  - **The camera follows the player** with `camera.Follow`, bounded by the level's extent plus open
    sky above.
  - **F1 is the contact view**: both sprites of every contact tinted red and a bar from the second
    body along the normal — so a normal pointing the wrong way is visible, not just a contact's
    existence.
  - Coins' glows stay when the coin is taken; they are separate entities, and tying them together
    is a parent reference the scene format does not have yet.
  - Checked by a temporary run with no input: the player stands on the floor at exactly its
    authored height, the crates rest one slop deep, and the stacked crate holds two slops up.
  - **The rotating-box contact was verified on the earlier scene's spinning bolt**: depth matching
    the hand-derived answer and a normal rotating with the box each frame. The saw is the same case
    at the new scale.
