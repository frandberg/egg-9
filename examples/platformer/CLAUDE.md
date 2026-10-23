# examples/platformer/

A small platformer: the first example project, a game made with egg-9 the way any game is, and the
app the engine and the editor are worked on through. The root `CLAUDE.md` holds the test tiers and
the smoke-test command; `src/application/CLAUDE.md` holds the app contract its game implements.

## Working from here

- **The root build is the engine's alone; the game and its export are built here, and the editor run on it**, from
  `examples/platformer/`, with the steps every project has (root `CLAUDE.md`, `### Build & run`, in a
  project). `zig build run` opens a 960×540 window titled "Platformer"; `zig build editor` opens the
  editor on the platformer, at the scene opened last or `project.zon`'s `first_scene`.
- **A smoke test runs the installed binary, not `zig build run`**, and interrupts it within seconds:
  the command is the root `CLAUDE.md`'s, `### Verifying changes`.

## The project

- **The platformer is a project like any other**: `project.zon` — its name, bundle identifier,
  registry, first scene, game and program — and `build.zig`, one call to `egg9.project.add`
  (`build/project/project.zig`), the call every project makes. `build.zig.zon` names egg-9 by path,
  `../..`, the checkout it sits in. Every platformer-specific value lives in `project.zon` and nowhere
  else; if one appears under `build/`, it is in the wrong file. If something it needs is not
  reachable through the root `build.zig`'s `pub` declarations, that is a gap in egg-9's public surface.
- **A game and the platform it runs on, apart** (`application`, `src/application/CLAUDE.md`).
  - **The game is `src/game/`, a module of its own** (`game`): `Game` in `Game.zig`, and `root.zig`
    exporting it. **`Game` is the app**: it declares the one canvas it draws to (`.main`), the device,
    its 60 Hz step, that closing quits and that it starts on a scene, and is handed the canvas, its
    input, the device and the scene by whatever runs it — the runtime alone, or the editor playing the
    scene. It never creates a window and never quits: Escape returns `.quit` from `onUpdate`, and its
    host decides what that means.
    Game data — camera, live world, physics, renderer — is the game's. The asset *manager* is not: the
    game names assets by uuid and reaches them through `ctx.assets`.
  - **The program is `src/root.zig`: the game, its platform, its window and where it starts** — GLFW
    and Vulkan with rendering and presentation, the `.main` canvas as a 960×540 window titled
    "Platformer", and the level as the scene it starts on, as `app_desc` for the runtime. Nothing else
    is the program's, which is the point: the editor runs the same game on its own platform, in a
    panel it sizes itself, on the scene it is editing.
  - **`asset_names` is a module of its own**, imported by the game and the program (`build/CLAUDE.md`
    has why).
- **The game is only engine calls plus game logic, and that is the check this example exists for.**
  Every engine feature is exercised here through the surface any game uses. Anything an app would
  otherwise write as plumbing — the window, surface and renderer chain, asset ownership, sprite
  resolution, scene loading, camera control, the program around the game — belongs in the engine, and
  `src/game/Game.zig` is where that shows: if a feature needs scaffolding here, the engine is missing
  an API.
  - **No tools of its own.** A tool written for the platformer alone is engine work aimed at the wrong
    place. The asset pipeline's own fixtures are `tests/assets/`; the platformer's art is files,
    edited as any game's art is.
  - **No stress path.** A benchmark is not a feature test: measuring the renderer means a benchmark in
    `bench/`, beside `bench/physics.zig`, not a switch in the example.

## The assets

- **`assets/` is the asset tree, with `registry.json` at its root**, which makes the registry's own
  directory the single anchor for every `source_path` (`src/assets/CLAUDE.md`). The entries:
  - `platformer` (atlas) and `bg_sky`, `bg_hills_far`, `bg_hills_near` (textures) are the art,
    placeholder pixel art.
  - `level` is the scene; `ground`, `platforms` and `grass` are tilemaps, each pointed at by the scene
    entity tagged the same; `coin` and `crate` are prefabs, the level's coins and crates their
    instances; `inter` is a font, Inter (`fonts/`, with its OFL licence), baked to a distance-field
    page at build time, which the level's sign and the coin counter are written in.
  - The atlas and the textures declare `color_space: srgb`. That is not a default; see
    `src/runtime/CLAUDE.md` for why `linear` silently washes colour art out, and
    `src/tools/asset_registry/CLAUDE.md` for why `add` echoes the field it wrote.
- **The art is placeholder pixel art, committed as files**: the atlas PNG and its Aseprite-array JSON,
  its normal map, and the three background PNGs. A real export with the same frame names drops in with
  no other change.
  - **The atlas carries its animations as Aseprite frame tags**: `idle`, `run` (`player_run`,
    `player_run_2`), `jump`, and `coin` (`coin`, `coin_spin`, ping-pong). A tag is a contiguous run of
    frames, so a tag's frames sit together on the page. The level names sprites, never indexes them, so
    relaying the page changes nothing else.
  - **16 px cells on a 20 px grid, edges extruded 2 px into the gaps.** Nearest filtering at a
    fractional camera position can sample one texel past a quad's edge; without extrusion that is the
    neighbouring sprite, a seam between ground tiles.
  - `pixel` is one white texel, and nothing draws it.
  - Rotated and trimmed frames are covered by `src/core/assets/frame_shapes_test_atlas.json`, not by
    this atlas.
  - **The atlas has a normal map, derived from its page** (`atlases/platformer_n.png`, the registry's
    `normal_map`), so every sprite and tile is lit by the direction its light comes from. Per frame, a
    height field — a bevel rising over three pixels from every transparent pixel inside the frame,
    never from its border, so a tile that fills its cell tiles without a seam, plus the art's
    brightness — and normals by its slope, never read across a frame; the padding extruded as the
    page's is. The script that derives it is not committed (no tools of its own); a real normal map,
    painted or exported, drops in under the same name.
- **Scale: 16 art pixels to a world unit, 48 screen pixels to a world unit, nearest filtering.** The
  first and the last are the art's own — `pixels_per_unit: 16` and `filter: nearest` on the atlas and
  the three backgrounds in `registry.json` — and size and sample sprites, tiles and background tiles
  alike; the second is the camera's starting zoom (`screen_pixels_per_unit` in `Game.zig`), the game's
  own and no one else's — the editor frames the scene itself. A tile is one unit, so the level sits on
  a whole-number grid, and three screen pixels per art pixel is a whole multiple, so pixels stay square
  at the starting zoom. Zooming is allowed and goes uneven; zoomed out, mipmaps keep the art clean.
  The backgrounds have full chains, the atlas two levels — as deep as its 2 px extrusion keeps sprites
  apart (`src/runtime/CLAUDE.md`). Zooming further out than half size would need wider padding in
  `platformer.png`.

## The scene and the live world

- **The level holds the engine's components only; what an entity means is the game's.** A scene holds
  `engine.scene.Components` and nothing a game defines (`src/engine/CLAUDE.md`, `scene/`).
  - **One-offs by tag:** the player and the saw are the constants the build generates from their tags
    (`asset_names.level_entities.player`, `saw`, which the game reads as `tagged`), and the saw turns
    at `saw_spin_speed`, a constant in game code.
  - **Kinds by prefab:** the five coins and four crates are instances of `prefabs/coin.json` and
    `prefabs/crate.json`, their sprite and body there once — and the coin's `animation` and `light`, and
    its `glow`, an entity under its root, so every coin spins, lights and glows with no game code,
    and a coin placed in the editor has its glow. A coin is a coin by being an instance of
    `asset_names.coin`, so one placed in the editor is one. `crate_4`, tinted blue, keeps its own
    sprite: an override.
  - **Scenery has no role**: an entity the game does not name is drawn and collides, and touching it
    means nothing.
- **The scene is data: `assets/scenes/level.json`, which the game starts on and loads** — an asset
  like any other; the editor serves its unsaved edits under the same handle while it plays.
  `loadLevel` is the full example of the authored → live pattern (`src/engine/CLAUDE.md`, `entities/`): components in the
  file, and whatever shape the game likes at run time — here `Sprite`, a fat live struct of a resolved
  quad, a body, a role and what else the frame needs, in a `SlotMap`. Tilemaps' quads, text's glyphs
  and shapes' quads are built once and kept in lists of their own, since they never move — the level
  has no shapes, but one placed in the editor is drawn in play.
  - **Handed which scene, never the scene.** The game declares `start_scene`, and `onInit` is handed
    the level by the program or the scene open in the editor; it checks the handle and loads the level
    in `loadLevel`, the level's code by the level's names (`tagged`). Any other scene is
    `error.UnknownScene` — the editor's status line says so on Play. A second level would be a second
    load of its own, picked here and gone on to from the first. No `onSceneLoad` callback: loading is
    synchronous, so the game has its scene on the next line (`src/application/CLAUDE.md`).
  - **Sprites are named, not indexed** — `SpriteRef` holds the name, which survives the atlas being
    re-exported in another order.
  - **One spawn pass, then a link.** Each drawn entity is placed where the level's hierarchy puts it
    (`engine.scene.Hierarchy`) and gets its live handle; a second walk then gives each one whose parent
    is drawn its parent's handle, since a child's uuid may sort before its parent's. Taking a coin destroys
    what is placed under it (`destroyWithChildren`). Nothing with children moves, so nothing follows a
    parent each frame; `"a live world follows a moving parent: the recipe"` in
    `src/engine/scene/hierarchy.zig` is what to copy the day something does.
  - **`level.json` is in exactly the shape `Scene.save` produces** — every field present, components in
    declaration order, sorted by uuid, no trailing newline — so an editor's first save is a no-op diff.
    Edit it with the editor; a hand edit keeps that shape.

## What the level's entities are for

JSON has nowhere to say it, and several are fixtures, not decoration. All are on the one `platformer`
page, so the whole level is one bound texture and one draw.

- **The ground is one entity with a `tilemap` and a `tilemap_collider`** (`assets/tilemaps/ground.json`,
  25 × 3 cells from x = −12, y = −4, at `z = 0.5`), its solid cells merged into two static boxes either
  side of the two-cell gap at x = 4 and 5, which holds the saw.
- **The platforms are one entity with a `tilemap` and a `tilemap_collider`**
  (`assets/tilemaps/platforms.json`, 10 × 3 cells from x = −6, y = 1, at `z = 0.5`: three planks on
  the top row, four on the bottom, the middle row empty). Each plank is a one-way tile whose collider
  is inset to the top three eighths of its cell (`one_way` and `inset`, `src/assets/CLAUDE.md`). Each
  row of planks merges into one body — a row of seamless boxes, which is what a body sliding along it
  wants.
- **Crates** are their own entities at `z = 0.5`, dynamic. **A tilemap is the backdrop at its depth** —
  its tiles' `sort_order` is below a sprite's (`src/engine/CLAUDE.md`) — so a crate on the ground,
  both at 0.5, is drawn over it whatever order they are handed to the renderer in, and the editor's
  view stacks them as the game does with nothing to imitate.
- **The two `bush`es at x = −1 and −0.25, *equal* `z = 0.6`, overlapping on purpose.** `.less` would
  reject the second and make it vanish in the overlap; `.less_or_equal` lets it paint over. The
  tie-break is the order quads are handed over, which is the scene's **uuid order** — the right bush's
  uuid sorts after the left's, so the right bush must be in front. Give either a new uuid and check the
  pair still overlaps the same way.
- **A `glow` behind every coin**, the coin prefab's entity under its root, at its centre and `0.05`
  farther (`z = 0.45` in the world against the coin's `0.4`, tint alpha 0.75): blending, and a prefab
  of several entities — each coin's glow an entity its instance makes, with no tag of its own
  (`asset_names.coin_entities.glow` names the prefab's glow, `engine.scene.findInstanceEntity` a coin's). The glow is a
  soft alpha falloff, so the background shows through it and the coin composites over it; a
  hard-edged square there would mean blending never reached the pipeline, and a glow *over* the coin
  would mean the depth sort did not.
- **The tinted `crate` at x = 9**: the multiply against the sampled texel, visible against its
  untinted neighbours.
- **The `grass` tilemap at `z = 0.1`, in front of the player (`0.3`)**: back-to-front order — and why
  it is a tilemap of its own rather than cells of the ground, since a tilemap has one depth. Six
  `grass_front` tiles from x = −3, y = −3, none solid, and no `tilemap_collider`: it draws and nothing
  collides with it. The player starts in it, feet hidden; walking out shows them.
- **The `sign` under the lower planks** ("Down + jump: drop down", `z = 0.55`, centred at x = −4.5): a
  `text` component in `inter`, 0.3 units to the em, so text drawn through the sprite pass is seen at
  the game's own scale — where to look that it stays sharp at the starting zoom and zoomed either way,
  which a distance field is for. Its glyphs are built once in `onInit` (`text.buildQuads`), as tiles
  are, and `measureDrawnBounds` counts it.
- **The `saw`, spinning at 3 rad/s with a box collider**: its contacts exercise a *rotating* box
  against the player's circle, and the normal arrow visibly turns with it. It also keeps the bytes the
  renderer writes changing every frame, so a write race between frame slots shows rather than being
  masked by identical data.
- **The level is at dusk** — the engine's lighting exercised through data, as its other features are:
  the scene's environment (a blueish ambient of 0.3/0.32/0.48, ACES, bloom above 0.9 at 0.4), a warm
  `light` on every coin through its prefab, a lantern on the player and a red light on the saw, the
  coins' glows and the sign `unlit`. The game hands the renderer the scene's environment
  (`level.settings.environment`) and draws each entity's light, following it as it moves; the coin counter
  is on the screen layer, past the light. Every light is at the default height, one unit. **How it
  looks is for a person to judge**: no test pins it.

## How it plays

- **Arrows or A/D run, Space/Up/W jumps, Down + jump drops through a plank, the scroll wheel zooms, F1
  shows the physics view, `[` / `]` halve and double the physics sub-steps (logged, 1 to 16).** The
  `body` component carries the physics — collider, kind, sensor, one-way — and the game's `Role`,
  given by tag or prefab, says what touching a thing does: `player`, `coin` or `hazard`. How a thing
  moves is data; what touching it means is game logic in `handleContacts`.
- **The player animates by state**: a `Playback` the game keeps, switched to `jump`, `run` or `idle`
  each update (`platformer_animations`, so renaming a tag breaks the build), its quad re-resolved from
  the frame showing (`sprite.resolveFrame`). Every animated sprite is drawn that way.
- **The player is kinematic and its movement is game code** over one engine call, `moveAndSlide`:
  acceleration on the ground and less in the air, gravity applied by the game, **coyote time** and a
  **jump buffer** (0.1 s each — the grace frames that make jumps feel fair), a variable jump height
  (releasing cuts upward speed), and down + jump setting `pass_one_way` for 0.2 s. This is the split
  the engine is built around: the world says where the player can go and whether it landed; how a jump
  feels is the game's.
- **Crates are dynamic**: they fall and stack, can be stood on without moving, and are pushed by
  walking or jumping into their side. **Coins** are sensors, collected on touch (body and sprite
  removed after the contact loop, never during it), and a glow placed under a coin goes with it. **The
  saw** is a kinematic sensor whose spin turns its box collider; touching it, or falling out of the
  level, respawns.
- **At rest with no input**, the player stands on the floor at exactly its authored height, the crates
  rest one slop deep, and the stacked crate holds two slops up.
- **A coin counter in the top-left corner** ("Coins 2/5"), written in `inter` on the screen layer
  (`text.draw` with `Placement.layer = .screen`), placed by `renderer2d.screen.locate` and scaled by
  the canvas's content scale, with a shadow farther behind it. It keeps to the corner whatever the
  camera does and however the window or the editor's viewport is sized.
- **The camera follows the player** with `camera.Follow`, bounded by the level's extent
  (`engine.scene.measureDrawnBounds`) plus open sky above; `camera.PanZoom` zooms it.
- **The game owns its `Renderer2D` and renders to its canvas's target, asked for each frame** — the
  window's surface under the runtime, the editor's viewport while it plays; the renderer sizes itself
  from that target, and the camera follows within the canvas's `framebufferSize`.
- **The background is three `Renderer2D` background layers**, made once in `onInit` from their
  textures (`renderer2d.background.resolve`, each tile its texture at the art's own scale and filter)
  and drawn every frame: a sky that barely moves and stops at the horizon, and two hill bands at a
  quarter and half the camera's speed. The scene clear is the sky's own top colour, so the sky has no visible top edge.
  Running through the level, with the camera following, is the parallax check.
- **F1 is the physics view, `physics.World.debugDraw` through the renderer's `Lines`**: every collider
  outlined, those touching in red, and an arrow from the second body along each contact's normal — so
  a normal pointing the wrong way is visible, not just a contact's existence. It also casts a ray down
  from the player (`physics.World.castRay`, the player's own body excluded by the filter) and draws it
  to the ground with the surface's normal, red at full length over a drop. Standing at the start, the
  ray meets the ground's top half a unit below the player's centre, normal straight up.
