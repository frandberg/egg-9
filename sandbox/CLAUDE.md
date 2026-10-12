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
    `src/assets/CLAUDE.md`. The six entries are fixtures, and some of them are chosen rather than
    arbitrary:
    - `test_alpha.png` is RGBA with a left-to-right alpha ramp, so blending is *observable*. The
      other texture is opaque, and against it blended and unblended output are identical.
    - `test_atlas` is a legible set of shapes, one texture for the whole scene. It has nothing
      rotated or trimmed: those conventions are covered by
      `src/core/assets/frame_shapes_test_atlas.json`, a layout-only fixture beside the tests that
      read it (see `build/internal/modules.zig`).
    - `demo` is the scene; `triangle_vert`/`triangle_frag` are the only shader-kind assets, so they
      keep the asset shader pipeline exercised though nothing loads them at run time.
    - Every one declares `color_space: srgb`. That is not a default; see `src/runtime/CLAUDE.md` for
      why `linear` silently washes colour art out, and why `add` echoes the field it wrote.
- **The sandbox is the engine's feature test bed, and its app code is only engine calls plus game
  logic.** Every new engine feature gets exercised here, through the same public surface a game
  would use. Anything an app would otherwise write as plumbing — the window/surface/target/renderer
  chain, atlas ownership, sprite resolution, scene loading, camera control — belongs in the engine,
  and this file's `Application.zig` is the check: if a feature needs scaffolding here, the engine is
  missing an API. It went from 398 lines to 125 (before physics was added to it) when `WindowView`, `AtlasSet`, `SpriteRef`,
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
  `placement` and `editorView`; the last is the editor contract in `editor/CLAUDE.md`.
- **The scene is data: `assets/scenes/demo.json`, loaded in `onInit` by game code.** `SceneSprite`
  is the *authored* type the file holds — position, a `SpriteRef` (atlas + sprite *name*), tint,
  spin speed — and `Sprite` is the *live* type the frame works on: a resolved `BatchRenderer.Quad`
  plus the spin. `onInit` loads the scene with `Scene.loadAsset`, resolves each `SpriteRef` through
  an `AtlasSet` (which loads each atlas once and unloads them all in `onDeinit`), and creates the
  live sprite in an `engine.EntityStore`. It is the full example of the authored → live pattern
  described in `src/engine/CLAUDE.md`.
  - **No `onSceneLoad` callback, deliberately.** The game asks for the scene and has it on the next
    line, because `loadScene` is synchronous; a callback fired from inside that call would hand back
    what the game just asked for. A load callback belongs with *asynchronous* scene requests, where
    only the runtime knows when a load finishes — see the root `CLAUDE.md`.
  - **Sprites are named, not indexed** — `SpriteRef` holds the name. `"bolt"` survives the atlas
    being re-exported in another order; the generated `test_atlas_sprites.bolt` index is for code,
    not for data that outlives a build.
  - **One spawn pass**, because no sprite refers to another. The two-pass recipe in
    `src/engine/scene/scene_test.zig` is what to copy the day one does.
  - It was verified to reproduce the hand-placed world it replaced exactly: a first-frame dump of
    every quad (transform, source rect, rotation flag, tint) diffed identical against the old code,
    and re-saving the parsed scene reproduces `demo.json` byte for byte. The same dump was diffed
    again when `atlas`/`sprite` became one nested `sprite` object.
- **What each sprite in `demo.json` is for** — JSON has nowhere to say it, and these are fixtures,
  not decoration:
  - **The row of eight at `y = 0.75`** (circle through star): purely to show the atlas page reads
    correctly — eight distinct shapes from one texture, so the whole scene is one bound texture and
    one draw, which is the point of an atlas.
  - **`checker` and `bars` at *equal* `z = 0.4`, overlapping on purpose.** `.less` would reject the
    second and make it vanish in the overlap; `.less_or_equal` lets it paint over, which is what
    back-to-front order means for co-planar sprites. The tie-break is creation order, which is the
    scene's **uuid order** — the bars' uuid sorts after the checker's, and that is what is relied on.
    Give either a new uuid and check the pair still overlaps the same way.
  - **`heart` (`z = 0.8`) and `ring` (`z = 0.2`)**: blending. Both are mostly transparent, so
    whatever sits behind shows through their holes; a hard-edged rectangle there would mean blending
    never reached the pipeline.
  - **`gear`, tinted green**: the multiply against the sampled texel, visible independently of
    everything else.
  - **`moon` (`z = 0.2`) and `bolt` (`z = 0.95`) at the same spot**: back-to-front sorting. The bolt
    is farthest and so must be drawn *behind* the moon, whatever order the scene lists them in —
    which in a uuid-ordered file is no particular order at all, so the sort is the only thing putting
    it there. It also has `spin_speed: 0.6`: without something animated, the quad buffer receives
    identical bytes every frame, which is what once made a single-buffered write race invisible.
- **Physics: colliders are authored, contacts are shown.** `SceneSprite.collider` is an optional
  `engine.physics.Collider` and `player` marks the sprite the arrow keys move (the yellow star). Every
  update writes each sprite's transform into its body, calls `findContacts`, tints both sprites of
  every contact red, and draws a thin bar from the second body along the normal — so a normal pointing
  the wrong way is visible, not just a contact's existence.
  - **The spinning `bolt` has a box collider** on purpose: its contacts exercise a *rotating* box
    against the player's circle, and the normal visibly turns with it. Verified by a temporary run with
    the player placed on the bolt: depth 0.09 (0.02 to the face plus the 0.07 radius, which is the
    hand-derived answer) and a normal rotating 0.01 rad per frame with the box.
  - Circles, squares, the gear and the checker carry colliders; the rest are decoration, which keeps
    `collider: null` exercised in the file too.
  - `demo.json` is written in exactly the shape `Scene.save` produces — every field present,
    `null`/`false` explicit, no trailing newline — so an editor's first save of it is a no-op diff.
