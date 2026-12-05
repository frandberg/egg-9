# examples/platformer/

A small platformer: the first example project, a game made with egg-9 the way any game is, and the
app the engine and the editor are worked on through. The root `CLAUDE.md` holds the test tiers and
the smoke-test command; `src/application/CLAUDE.md` holds the app contract its game implements.

## Working from here

- **The root build is the engine's alone; the game and its export are built here**, from
  `examples/platformer/`, with the steps every project has, through the editor's tools (root
  `CLAUDE.md`, `### Build & run`, in a project). `egg9 build examples/platformer run` opens a 960×540
  window titled "Platformer"; `zig build editor -- examples/platformer` at egg-9's root opens the
  editor on it, at the scene opened last or `project.zon`'s `first_scene`.
- **A smoke test runs the installed binary, not the `run` step**, and interrupts it within seconds:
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
    Game data — the running level, its camera and physics, the renderer — is the game's. The asset
    *manager* is not: the game names assets by uuid and reaches them through `ctx.assets`.
  - **The program is `src/root.zig`: the game, its platform, its window and where it starts** — a
    window system and a GPU with rendering and presentation, on those the build chooses (`-Dgpu`,
    `-Dwindow-system`), the `.main`
    canvas as a 960×540 window titled "Platformer", and the level as the scene it starts on, as
    `app_desc` for the runtime. Nothing else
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
    instances; `player_animator` and `coin_animator` are animators (`animators/`), the player's and
    every coin's; `inter` is a font, Inter (`fonts/`, with its OFL license), baked to a distance-field
    page at build time, which the level's sign and the coin counter are written in.
  - The atlas and the textures declare `color_space: srgb`. That is not a default; see
    `src/runtime/CLAUDE.md` for why `linear` silently washes color art out, and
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
    neighboring sprite, a seam between ground tiles.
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
  alike; the second is the level's `camera` entity's projection (`fixed_scale: 48`), the scene's starting
  view — the editor frames the scene itself. A tile is one unit, so the level sits on
  a whole-number grid, and three screen pixels per art pixel is a whole multiple, so pixels stay square
  at the starting zoom. Zooming is allowed and goes uneven; zoomed out, mipmaps keep the art clean.
  The backgrounds have full chains, the atlas two levels — as deep as its 2 px extrusion keeps sprites
  apart (`src/runtime/CLAUDE.md`). Zooming further out than half size would need wider padding in
  `platformer.png`.

## The scene and the live world

- **The game is the engine's common case plus what the level means**: it makes a `Renderer2D`,
  loads the scene it is handed into an `engine.World2D` drawn by it (`World2D.load`), and each step
  updates the world first — physics, then what touching things means, the player's move, the
  camera — and each frame renders it between steps. The world is the engine's live world (`src/engine/CLAUDE.md`,
  `world2d/`): every sprite, animator, light, tile, text, shape and body, the backdrops, the
  environment and the starting camera. What `Game.zig` adds is the level's meaning, as the game's own
  data keyed by the world's ids (`World2D.Id`) — the player's movement and what its animator is told,
  coins taken with `world.remove` and counted, the saw sending the player back, the camera's
  following and zoom, the debug view — and nothing of it is kept in the world. It moves the player
  only through the world — `world.moveAndSlide`, `world.place` to face the other way and
  `world.teleport` to respawn, drawn at the start at once —
  so the player's transform is current all frame; the step's contacts (`world.contacts`) name the ids
  it holds.
- **The level holds the engine's components only; what an entity means is a game's.** A scene holds
  `engine.scene2d.Components` and nothing a game defines (`src/engine/CLAUDE.md`, `scene/`).
  - **One-offs by tag:** every entity's tag is a constant the build generates
    (`asset_names.level_entities.player`, `saw`, `coin_1`, …), which the game finds an entity by
    (`world.findByUuid`): the player, the saw and the coin counter (`tagged`). The saw turns by its
    body's `angular_velocity`, data in the level.
  - **Scenery means nothing**: an entity the game does not name is drawn and collides, and touching it
    does nothing.
  - **Kinds by prefab:** the five coins and four crates are instances of `prefabs/coin.json` and
    `prefabs/crate.json`, their sprite and body there once — and the coin's `animation` and `light`, and
    its `glow`, an entity under its root, so every coin spins, lights and glows with no game code,
    and a coin placed in the editor has its glow. `crate_4`, tinted blue, keeps its own sprite: an
    override.
  - **The animators are assets of their own** (`animators/player.json`, `animators/coin.json`,
    registered as `player_animator` and `coin_animator`): the player's states `idle`, `run` and
    `jump` on `grounded` and `speed`, the coin's one ping-pong spin. The entities name them
    (`animation`), every coin through its prefab, and a game sets the player's parameters by
    `asset_names.player_animator_parameters`.
  - **Every coin is in the `coins` collection** (`scenes/level.collections.json`, named in the
    level's registry entry): `asset_names.level_collections.coins`, the five in order, which the game
    finds at load and holds one id each of — a coin is a coin by being listed there, so one placed in
    the editor and added to the collection is one.
- **The level is a scene: `assets/scenes/level.json`, which the game starts on** — an asset like any
  other; the editor serves its unsaved edits under the same handle while it plays. **Handed which
  scene, never the scene**: the game declares `start_scene`, and `onInit` is handed the level by the
  program or the scene open in the editor, and loads whichever it is handed. What it gives meaning to
  it finds by the level's generated uuids, so on another scene it finds none of it — no player, no
  coins — and the scene runs as the common case. No `onSceneLoad` callback: loading is synchronous, so
  the game has its world on the next line (`src/application/CLAUDE.md`).
  - **Taking a coin takes what is placed under it**: `world.remove` removes an entity with its
    descendants, the coin's glow — inside the contact loop, since removing a body leaves the step's
    contacts as they were; the coin's id is cleared on the first, so a second contact with it counts
    nothing.
- **Its settings are the level's**: the dusk environment, the sky's clear color (its own top color,
  so the sky has no visible top edge), gravity of 30 — which the player's own falling reads too — the
  three backdrops, and the `camera` entity at the player's start, named the starting camera, which
  the game then moves.
  - **Sprites are named, not indexed** — `SpriteRef` holds the name, which survives the atlas being
    re-exported in another order.
  - **`level.json` is in exactly the shape `Scene2D.save` produces** — every field present, components in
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
- **A `glow` behind every coin**, the coin prefab's entity under its root, at its center and `0.05`
  farther (`z = 0.45` in the world against the coin's `0.4`, tint alpha 0.75): blending, and a prefab
  of several entities — each coin's glow an entity its instance makes, with no tag of its own
  (`asset_names.coin_entities.glow` names the prefab's glow, `engine.scene2d.findInstanceEntity` a coin's). The glow is a
  soft alpha falloff, so the background shows through it and the coin composites over it; a
  hard-edged square there would mean blending never reached the pipeline, and a glow *over* the coin
  would mean the depth sort did not.
- **The tinted `crate` at x = 9**: the multiply against the sampled texel, visible against its
  untinted neighbors.
- **The `grass` tilemap at `z = 0.1`, in front of the player (`0.3`)**: back-to-front order — and why
  it is a tilemap of its own rather than cells of the ground, since a tilemap has one depth. Six
  `grass_front` tiles from x = −3, y = −3, none solid, and no `tilemap_collider`: it draws and nothing
  collides with it. The player starts in it, feet hidden; walking out shows them.
- **The `sign` under the lower planks** ("Down + jump: drop down", `z = 0.55`, centered at x = −4.5): a
  `text` component in `inter`, 0.3 units to the em, so text drawn through the sprite pass is seen at
  the game's own scale — where to look that it stays sharp at the starting zoom and zoomed either way,
  which a distance field is for. Its glyphs are built once when the level loads, as tiles are, and
  the level's `bounds` count it.
- **The `saw`, turning at 3 rad/s by its kinematic body's `angular_velocity`**: a *rotating* box,
  whose contacts and their normals turn with it in a physics view (`World2D.drawDebug`). It also keeps the bytes the
  renderer writes changing every frame, so a write race between frame slots shows rather than being
  masked by identical data.
- **The level is at dusk** — the engine's lighting exercised through data, as its other features are:
  the scene's environment (a blueish ambient of 0.3/0.32/0.48, ACES, bloom above 0.9 at 0.4), a warm
  `light` on every coin through its prefab, a lantern on the player and a red light on the saw, the
  coins' glows and the sign `unlit`. The world sets the level's environment on its renderer group
  and adds each entity's light, which follows it as it moves; the coin counter is on the screen layer, past the light.
  Every light is at the default height, one unit. **How it looks is for a person to judge**: no test
  pins it.

## How it plays

- **Arrows or A/D run, Space/Up/W jumps, Down + jump drops through a plank, the scroll wheel zooms, F1
  shows the physics view, `[` / `]` halve and double the physics sub-steps (logged, 1 to 16), Escape
  quits.** Quitting is asked of the host (`Request.quit`): the runtime ends the program, the editor
  stops playing. The `body` component carries the physics — collider, kind, sensor, one-way — and
  what touching a thing means is game logic in `handleContacts`: a coin is taken, the saw sends the
  player back.
- **The player animates by its animator**, `player_animator`: states `idle`, `run` and `jump` (frame
  tags of the atlas), parameters `grounded` and `speed`, and transitions — to `jump` from any state
  when `grounded` is unset, to `run` when it is set and `speed` is above 0.5, to `idle` when set and
  below. The game tells it `grounded` and `speed` each update by the ids the build generates
  (`animators.setBool(animator, asset_names.player_animator_parameters.grounded, …)`, `setFloat`);
  which clip is which is the animator's, edited in the inspector. It faces the way it runs by its
  entity's x scale (`world.place`).
- **The player is kinematic and its movement is game code** over one engine call, `world.moveAndSlide`:
  acceleration on the ground and less in the air, the level's gravity applied by the game, **coyote
  time** and a **jump buffer** (0.1 s each — the grace frames that make jumps feel fair), a variable
  jump height (releasing cuts upward speed), and down + jump setting `pass_one_way` for 0.2 s. This is
  the split the engine is built around: the world says where the player can go and whether it landed;
  how a jump feels is the game's.
- **What else moves is data**: the crates fall, stack, turn as they land and tip off an edge, and are
  pushed by walking or jumping into their side (dynamic bodies, carried to what draws them by the
  world's step), the saw turns, the coins spin and glow. **Coins** are sensors, collected on touch, and a glow placed under a coin goes
  with it. **The saw** is a kinematic sensor whose spin turns its box collider; touching it, or falling
  out of the level, respawns.
- **At rest with no input**, the player stands on the floor at exactly its authored height, the crates
  rest one slop deep, and the stacked crate holds two slops up.
- **A coin counter in the top-left corner** ("Coins 2/5"): the level's `coin_counter`, a text in
  `inter` with a shadow, anchored to the top-left (`screen_anchor`) 16 points in and an ascent down,
  22 points to the em — so it keeps to the corner whatever the camera does and however the window or
  the editor's viewport is sized, at the same size on a dense display. The game sets its string
  (`renderer.setString`) at load and on each coin.
- **The camera follows the player** — the game's, through the engine's `camera.Follow2D` on
  `&world.camera` — bounded by the level's extent (`world.bounds`) plus open sky above;
  `camera.PanZoom2D` zooms it, within a quarter and four times the starting zoom.
- **The game owns its `Renderer2D` and the world borrows it** — made in place in `onInit`, freed after
  the world in `onDeinit`; the world renders to the canvas's target, asked for each frame (the
  window's surface under the runtime, the editor's viewport while it plays), and the renderer sizes
  itself from that target.
- **The background is the level's three backdrops**, resolved when it loads (each tile its
  texture at the art's own scale and filter) and drawn every frame: a sky that barely moves and stops
  at the horizon, and two hill bands at a quarter and half the camera's speed. Running through the
  level, with the camera following, is the parallax check.
- **F1 is the physics view, `World2D.drawDebug` through the renderer's `Lines`**: every collider
  outlined, those touching in red, and an arrow from the second body along each contact's normal — so
  a normal pointing the wrong way is visible, not just a contact's existence. It also casts a ray down
  from the player (`physics2d.Simulation.castRay`, the player's own body excluded by the filter) and
  draws it to the ground with the surface's normal, red at full length over a drop. Standing at the
  start, the ray meets the ground's top half a unit below the player's center, normal straight up.
