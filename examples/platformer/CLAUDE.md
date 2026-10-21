# examples/platformer/

A small platformer, the example project the engine and editor are exercised on. The root `CLAUDE.md` holds the
build and smoke-test commands; `src/application/CLAUDE.md` holds the app contract its game
implements.

- **The platformer is a project like any other**: `examples/platformer/project.zon` — its name, bundle identifier,
  registry, first scene, game and program — and `examples/platformer/build.zig`, one call to
  `egg9.project.add` (`build/project/project.zig`), the same a project depending on egg-9 makes. Every
  platformer-specific value lives in `project.zon` and nowhere else; if one appears under `build/`, it is
  in the wrong file. `zig build run` runs it, `-Dkind` installs it, `zig build export` packages it.
- **`examples/platformer/` is a game and the platform it runs on, apart** (`application`; design in
  `docs/design/app-is-the-game.md`).
  - **The game is `src/game/`, a module of its own** (`game`): `Game` in `Game.zig`, and `root.zig`
    exporting it. **`Game` is the app**: it declares the one
    canvas it draws to (`.main`), the device, its 60 Hz step and that closing quits, and is handed the canvas, its input and the device
    by whatever runs it — the runtime alone, or the editor playing the scene. It never creates a
    window and never quits: Escape returns `.quit` from `onUpdate`, and its host decides what that
    means. Game data (camera, live world, physics, renderer) lives here, owned by the game. The asset
    *manager* does not: the game names assets by uuid and reaches them through `ctx.assets`.
  - **The program is `src/root.zig`: the game, its platform and its window** — GLFW and Vulkan with
    rendering and presentation, and the `.main` canvas as a 960×540 window titled "Platformer", as
    `app_desc` for the runtime. Nothing else is the program's, which is the point: the editor runs the
    same game on its own platform, in a panel it sizes itself.
  - **It used to be one `Application.zig`**, which made the game impossible to host: its `onInit`
    created the window and loaded the *built* scene, so the editor could not play its unsaved edits
    with the game's own logic. It was then a game behind `engine.game` inside the `shell` module's
    `Shell`; the game is an app now and the shell is gone. Both changes were checked by a temporary
    probe logging every body, and the camera, after 120 frames with no input, before and after:
    byte-identical.
  - **`asset_names` is a module of its own**, imported by the game, not an anonymous import on each
    module that wants it: two anonymous imports of one generated file are two modules with one root
    file, a compile error in any compilation reaching both. The program imported it too while it named
    the scene to start in; only the game does now, and the module is ready for the next importer.
- **`examples/platformer/assets/` is the asset tree with `registry.json` at its root**, which is what makes
  the registry's own directory the single anchor for every `source_path` — see
  `src/assets/CLAUDE.md`. The entries:
  - `platformer` (atlas) and `bg_sky`/`bg_hills_far`/`bg_hills_near` (textures) are the art —
    placeholder pixel art, see below.
  - `level` is the scene; `ground`, `platforms` and `grass` are tilemaps, each pointed at by the
    scene entity tagged the same; `coin` and `crate` are prefabs, the level's coins and crates their
    instances; `inter` is a font, Inter (`fonts/`, with its OFL licence), baked to a distance-field
    page at build time, which the level's sign is written in.
  - The atlas and the textures declare `color_space: srgb`. That is not a default; see `src/runtime/CLAUDE.md` for
    why `linear` silently washes colour art out, and why `add` echoes the field it wrote.
- **The art is placeholder pixel art, committed as files**: the atlas PNG and its Aseprite-array JSON,
  and the three background PNGs. A real export with the same frame names drops in with no other
  change; edit them as any game's art is edited.
  - **The platformer has no tools of its own — a removal.** The art was drawn from code by
    `zig build sandbox-art` (`examples/platformer/tools/art.zig`), and two textures and two shaders nothing
    loaded sat in its registry so the build had something to compile. The platformer is a use case of
    the engine; a tool written for it alone is engine work aimed at the wrong place. The fixtures
    moved to `tests/assets/`, where the asset pipeline's own test builds them, and the art stays as
    the files the tool last wrote.
  - **The atlas carries its animations as Aseprite frame tags**: `idle`, `run` (`player_run`,
    `player_run_2`), `jump`, and `coin` (`coin`, `coin_spin`, ping-pong). The two second frames were
    drawn by the deleted art tool, run once more from the scratchpad (`git show 8967326^:…`) with them
    added — first checked to reproduce the committed atlas byte for byte, so every other sprite is the
    same pixels. A tag is a contiguous run of frames, so each new frame sits after its first and the
    page was relaid; the level names sprites, never indexes them, so nothing else changed.
  - **16 px cells on a 20 px grid, edges extruded 2 px into the gaps.** Nearest filtering at a
    fractional camera position can sample one texel past a quad's edge; without extrusion that is
    the neighbouring sprite, a seam between ground tiles.
  - `pixel` is one white texel. It was stretched into the contact view's bars; that view is
    the renderer's `Lines` now (`physics.World.debugDraw`), and nothing draws it.
  - The old `test_atlas` (48 px shapes) and `demo.json` went when the level replaced them; the
    checks they carried moved into the level, listed below. Rotated and trimmed frames are still
    covered by `src/core/assets/frame_shapes_test_atlas.json`.
- **The platformer is the engine's feature test bed, and its code is only engine calls plus game
  logic.** Every new engine feature gets exercised here, through the same public surface a game
  would use. Anything an app would otherwise write as plumbing — the window/surface/target/renderer
  chain, atlas ownership, sprite resolution, scene loading, camera control, the program around the
  game — belongs in the engine, and `src/game/Game.zig` is the check: if a feature needs scaffolding
  here, the engine is missing an API. It went from 398 lines to 125 (before physics was added to it) when a window helper, `AtlasSet`, `SpriteRef`,
  `Scene.loadAsset`, `camera.PanZoom` and `time.seconds` arrived, and the first frame's quads
  (transform, source rect, rotation flag, tint) were diffed identical against the version it
  replaced.
  - **The stress path is gone.** It generated N quads per frame to measure `BatchRenderer`, behind a
    `TEMPORARY` constant that was 0. A benchmark is not a feature test, and the numbers it produced
    are recorded in `src/engine/CLAUDE.md`; re-measuring means writing a benchmark, not reviving a
    switch in the sample app.
- **The level is at dusk** — the engine's lighting exercised through data, as its other features are:
  an `environment` entity (a blueish ambient of 0.3/0.32/0.48, ACES, bloom above 0.9 at 0.4), a warm
  `light` on every coin through its prefab, a lantern on the player and a red light on the saw, the
  three glows and the sign `unlit`. The game hands the renderer the scene's environment
  (`scene.findEnvironment`) and draws each entity's light, following it as it moves; the coin counter
  is on the screen layer, past the light. Written through the scene API in a temporary test, so the
  files are in `Scene.save`'s shape; checked by a temporary print (seven lights a frame, the
  environment read) and the body probe, unchanged. **How it looks is for a person to judge**: no
  screenshot is taken here.
  - **The atlas has a normal map, derived from its page** (`atlases/platformer_n.png`, the registry's
    `normal_map`), so every sprite and tile is lit by the direction its light comes from. Derived by a
    throwaway script, not committed (the platformer has no tools): per frame, a height field — a bevel
    rising over three pixels from every transparent pixel inside the frame, never from its border, so
    a tile that fills its cell tiles without a seam, plus the art's brightness — and normals by its
    slope, never read across a frame; the padding extruded as the page's is. A real normal map, painted
    or exported, drops in under the same name. The lights keep their default height of one unit,
    added to the level and the coin prefab when `height` was, so the files save byte-stable; the
    editor reads the page back and the saw's quad carries it.
- **The level holds the engine's components only; what an entity means is the game's.** A scene
  holds `engine.scene.Components` and nothing a game defines (`src/engine/CLAUDE.md`, `scene/`).
  - **One-offs by tag:** the player and the saw are the constants the build generates from their
    tags (`asset_names.level_entities.player`, `saw`, which the game reads as `tagged`), and the saw
    turns at `saw_spin_speed`, a constant in game code.
  - **Kinds by prefab:** the five coins and four crates are instances of `prefabs/coin.json` and
    `prefabs/crate.json`, their sprite and body there once — and the coin's `animation`, so every
    coin spins with no game code; a coin is a coin by being an instance of
    `asset_names.coin`, so one placed in the editor is one. `crate_4`, tinted blue, keeps its own
    sprite: an override.
  - **Reversals, in order:** `src/game/scene_types.zig` held the game's own `role` and `spin`
    components beside the engine's (`Game.Components`); then the coins were listed by name in game
    code; now they are a prefab's instances. The names were made unique for the second step —
    numbered left to right, `player_idle` became `player` — and stay.
- **Scale: 16 art pixels to a world unit, 48 screen pixels to a world unit, nearest filtering.** The
  first and the last are the art's own — `pixels_per_unit: 16` and `filter: nearest` on the atlas and
  the three backgrounds in `registry.json` — and size and sample sprites, tiles and background tiles
  alike; the second is the camera's starting zoom (`screen_pixels_per_unit` in `Game.zig`), the
  game's own and no one else's — the editor frames the scene itself. A tile is one unit, so the level sits on a whole-number grid, and three screen pixels per art pixel
  is a whole multiple, so pixels stay square at the starting zoom. Zooming is allowed and goes
  uneven; zoomed out, mipmaps keep the art clean. The backgrounds have full chains, the atlas two
  levels — as deep as its 2 px extrusion keeps sprites apart (`src/runtime/CLAUDE.md`). Zooming
  further out than half size would need wider padding in `platformer.png`.
- **The game owns its `Renderer2D` and renders to its canvas's target, asked for each frame** — the
  window's surface under the runtime, the editor's viewport while it plays; the renderer sizes itself
  from that target, and the camera follows within the canvas's `framebufferSize`. The window and
  surface are the runtime's.
- **The background is three `Renderer2D` background layers**, loaded in `init` and resolved every frame:
  a sky that barely moves and stops at the horizon, and two hill bands at a quarter and half the
  camera's speed. The scene clear is the sky's own top colour in linear space, so the sky has no
  visible top edge. Running through the level, with the camera following, is the parallax check.
- **The scene is data: `assets/scenes/level.json`, which the game loads in `onInit`** — an asset like
  any other; the editor serves its unsaved edits under the same handle while it plays. The file holds
  the engine's *components* — every entity a `tag`, the coins and crates a `prefab` (the rest of
  what they have coming from it), every drawn one a `transform` and a `sprite`,
  some a `body`, the ground, the platforms and the foreground grass a `tilemap` each, and the ground
  and the platforms a `tilemap_collider` — and `Sprite` is the
  *live* type the frame works on, a fat struct: a resolved `Renderer2D.Quad` (or, for a tilemap's
  entity, the range of its quads in `tiles`), the spin, the body, the role.
  The game loads the scene with `engine.scene.loadAsset`, every prefab instance made whole, and walks
  it with `constQuery` (`transform` + `sprite`, with `entity(uuid)` for the optional `body` and the
  `prefab` that makes a coin a coin), resolves
  each sprite through an `AssetSet` (which holds one reference per asset and gives them back in
  `deinit`), makes
  bodies with `World.addFromDesc`, and builds each tilemap's quads with `renderer2d.tilemap` and each
  colliding one's merged bodies with `physics.tilemap`, both on the map's grid
  (`transform.grid(map.cell_size)`). It is the full example of the authored → live pattern described in
  `src/engine/CLAUDE.md` — components in the file, whatever shape the game likes at run time.
  - **Scenery has no role**: an entity the game does not name is drawn and collides, and touching it
    means nothing.
  - **No `onSceneLoad` callback, deliberately.** The game asks for the scene and has it on the next
    line, because `loadScene` is synchronous; a callback fired from inside that call would hand back
    what it just asked for. A load callback belongs with *asynchronous* scene requests, where only the
    runtime knows when a load finishes — see the root `CLAUDE.md`.
  - **Sprites are named, not indexed** — `SpriteRef` holds the name, which survives the atlas being
    re-exported in another order.
  - **One spawn pass, then a link.** Each drawn entity is placed where the level's hierarchy puts it
    (`engine.scene.Hierarchy`) and gets its live handle; a second walk then gives each one whose
    parent is drawn its parent's handle, since a glow's uuid sorts before its coin's. Taking a coin
    destroys what is placed under it (`destroyWithChildren`). Nothing with children moves, so nothing
    follows a parent each frame; `"a live world follows a moving parent: the recipe"` in
    `src/engine/scene/hierarchy.zig` is what to copy the day something does.
  - **`level.json` is in exactly the shape `Scene.save` produces** — every field present, components
    in declaration order, sorted by uuid, no trailing newline — so an editor's first save is a no-op
    diff. It was written by a throwaway script each time the format changed (first written; then
    migrated to components, format 2; then its 69 ground tiles folded into one tilemap entity; then
    every transform given its `scale`, `{1, 1}`; then its 7 planks and 6 grass tiles folded into two
    more tilemap entities; then each `tilemap` split into the renderer's `{map}` and, where the map has
    solid tiles, physics' `tilemap_collider`, its cell size moving into the map files) and checked each
    time by a temporary patch that parsed and re-saved it: byte-identical. The scale and split
    migrations were also checked by the platformer's 120-frame body probe, unchanged.
    Then once more, through a temporary parse-and-save, when sprites and text gained `unlit` — the
    level and the prefabs, the one change each the new field. Then the three glows given their coins
    as parents, by hand, and an editor save byte-identical. Edit it with the editor from here on.
- **What the level's entities are for** — JSON has nowhere to say it, and several are fixtures, not
  decoration. All are on the one `platformer` page, so the whole level is one bound texture and one
  draw.
  - **The ground is one entity with a `tilemap` and a `tilemap_collider`** (`assets/tilemaps/ground.json`, 25 × 3 cells from
    x = -12, y = -4, at `z = 0.5`), its solid cells merged into two static boxes either side of the gap
    at x = 4..5, which holds the saw. It was 23 `ground_top` entities with a box each and 46
    `ground_fill` entities with none. Checked against that version with a temporary probe: the 69 tile
    quads land exactly where the 69 sprites were, and after 120 frames with no input every body rests
    where it did. The fill is solid now, under a solid top, which changes nothing a body can reach.
  - **The platforms are one entity with a `tilemap` and a `tilemap_collider`** (`assets/tilemaps/platforms.json`, 10 × 3
    cells from x = -6, y = 1, at `z = 0.5`: three planks on the top row, four on the bottom, the middle
    row empty). Each plank is a one-way tile whose collider is inset to the top three eighths of its
    cell — exactly the collider the planks had as entities. They were seven entities because a
    whole-cell tile could not say either thing; the tilemap format learned `one_way` and `inset` to
    replace them (`src/assets/CLAUDE.md`). Each row of planks merges into one body, so the seven
    bodies became two — and a row of seamless boxes is what a body sliding along it wants anyway.
    Checked with the 120-frame probe: every moving body and the camera rest exactly where they did.
  - **Crates** are their own entities at `z = 0.5`, dynamic. **A tilemap is the backdrop at its
    depth** — its tiles' `sort_order` is below a sprite's (`src/engine/CLAUDE.md`) — so a crate on
    the ground, both at 0.5, is drawn over it whatever order they are handed to the renderer in, and
    the editor's view stacks them as the game does with nothing to imitate. It was a convention
    once: tiles submitted first, here and in the editor alike.
  - **The two `bush`es at x = -1 and -0.25, *equal* `z = 0.6`, overlapping on purpose.** `.less`
    would reject the second and make it vanish in the overlap; `.less_or_equal` lets it paint over.
    The tie-break is creation order, which is the scene's **uuid order** — the right bush's uuid was
    chosen to sort after the left's, so the right bush must be in front. Give either a new uuid and
    check the pair still overlaps the same way.
  - **`glow` behind each of the first three coins**, each the coin's child at its centre and `0.05`
    farther (`z = 0.45` in the world against the coin's `0.4`, tint alpha 0.75): blending. The glow is a soft alpha falloff, so the background shows through it and the
    coin composites over it; a hard-edged square there would mean blending never reached the
    pipeline, and a glow *over* the coin would mean the depth sort did not.
  - **The tinted `crate` at x = 9**: the multiply against the sampled texel, visible against its
    untinted neighbours.
  - **The `grass` tilemap at `z = 0.1`, in front of the player (`0.3`)**: back-to-front order — and
    why it is a tilemap of its own rather than cells of the ground, since a tilemap has one depth. Six
    `grass_front` tiles from x = -3, y = -3, none solid — and no `tilemap_collider`: it draws and
    nothing collides with it, which is what splitting the tilemap into the renderer's component and
    physics' was for. The player starts in it, feet hidden; walking out shows them.
  - **The `sign` under the lower planks** ("Down + jump: drop down", `z = 0.55`, centred at x = −4.5):
    a `text` component in `inter`, 0.3 units to the em, so text drawn through the sprite pass is seen
    at the game's own scale — where to look that it stays sharp at the starting zoom and zoomed either
    way, which a distance field is for. Its glyphs are built once in `onInit` (`text.buildQuads`), as tiles are,
    and `measureDrawnBounds` counts it, inside the level's bounds already. Added by script in the
    shape `Scene.save` writes, checked by a temporary parse-and-save: byte-identical. The 120-frame
    body probe was unchanged.
  - **The `saw`, spinning at 3 rad/s with a box collider**: its contacts exercise a *rotating* box
    against the player's circle, and the normal bar visibly turns with it. Without something
    animated, the quad buffer receives identical bytes every frame, which is what once made a
    single-buffered write race invisible.
- **It plays as a platformer: arrows or A/D run, Space/Up/W jumps, Down + jump drops through a
  plank, the scroll wheel zooms, F1 shows contacts, `[` / `]` halve and double the physics sub-steps
  (logged).** The `body` component carries the physics — collider, kind, sensor, one-way — and the
  game's `Role`, given by name, says what touching a thing does: `player`, `coin` or `hazard`. How a thing moves is
  data; what touching it means is game logic in `handleContacts`.
  - **The player animates by state**: a `Playback` the game keeps, switched to `jump`, `run` or `idle`
    each update (`platformer_animations`, so renaming a tag breaks the build), its quad re-resolved
    from the frame showing (`sprite.resolveFrame`). Every animated sprite is drawn that way; it was
    three source rects swapped by hand. Checked by a temporary print: each coin alternates its two
    frames' page positions. The body probe was unchanged.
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
  - **A coin counter in the top-left corner** ("Coins 2/5"), written in `inter` on the screen layer
    (`Renderer2D.drawScreen`, `text.Placement.layer`), placed by `renderer2d.screen.locate` and scaled
    by the canvas's content scale, with a shadow one step farther behind it. It keeps to the corner
    whatever the camera does and however the window or the editor's viewport is sized. Checked by a
    temporary print (16 screen quads: the eight glyphs and their shadows) and in the editor's Play.
  - **The camera follows the player** with `camera.Follow`, bounded by the level's extent
    (`engine.scene.measureDrawnBounds`) plus open sky above.
  - **F1 is the physics view, `physics.World.debugDraw` through the renderer's `Lines`**: every collider outlined, those touching in
    red, and an arrow from the second body along each contact's normal — so a normal pointing the
    wrong way is visible, not just a contact's existence. It was the game's own code: sprites tinted
    red and tinted back every update, and a stretched white texel for each bar. It also casts a ray
    down from the player (`physics.World.castRay`, the player's own body excluded by the filter) and
    draws it to the ground with the surface's normal, red at full length over a drop. Checked by a
    temporary print: standing at the start, the ray meets the ground's top half a unit below the
    player's centre, normal straight up.
  - A coin's glow goes with it when it is taken: the glow is the coin's child. Checked by a temporary
    patch taking a coin on the second update: three entities placed under a parent, the world 19 → 17
    entities, nothing left under the taken coin.
  - Checked by a temporary run with no input: the player stands on the floor at exactly its
    authored height, the crates rest one slop deep, and the stacked crate holds two slops up.
  - **The rotating-box contact was verified on the earlier scene's spinning bolt**: depth matching
    the hand-derived answer and a normal rotating with the box each frame. The saw is the same case
    at the new scale.
