# egg-9

A personal project: I'm building a game engine from the ground up to learn how one works — the
GPU backend, the renderer, physics, assets, an editor, and how they fit together — and to make games
with it along the way.

It's written in Zig, on Vulkan and GLFW. A game is an app: it declares the window it draws to,
gets callbacks, and builds its world from scenes of components laid out in the editor. Rendering is
explicit rather than a scene graph: a game draws what it wants each frame.

It is early, changes often, and has only been run on macOS so far. Choices are written down beside
the code, in the `CLAUDE.md` files, with the alternatives and why they lost — which is half of what
there is to learn here.

## What's in it

- **Rendering** — depth-sorted sprites with per-quad filtering, view culling and growing capacity;
  tiled parallax backgrounds; tilemaps; lines; rectangles and circles, filled or outlined, their
  edges smooth at any size; a screen layer for HUDs, anchored to the output's corners and scaled
  with the display; text with shadows; sprites animated by an animator — Aseprite frame tags as
  states, transitions on parameters your game sets.
- **Light** — point lights over an ambient level, normal-mapped sprites, unlit quads, bloom, exposure
  and Reinhard or ACES tonemapping. Off by default, and exact when off.
- **Text** — fonts baked at build time into distance-field pages with kerning; sharp at any size,
  and fading cleanly when zoomed out.
- **Physics** — circles and boxes, sort-and-sweep and SAT, a sequential-impulse solver with
  sub-steps and speculative contacts, sensors, one-way platforms, a `moveAndSlide` character
  controller, rays and shape casts, and a debug view.
- **Scenes** — entities as components (transform, sprite, body, tilemap, text, shape, light, camera…)
  saved as readable JSON, beside settings a scene has one of — its environment, clear colour,
  backdrops, gravity and starting camera; tags that name entities for your code, checked at build
  time; prefabs of several entities, nested in each other, with per-component overrides on any entity
  of an instance; parents; a HUD as screen entities anchored to a corner. A scene is loaded and
  spawned into the engine's systems in a call each, your game keeping its entities as it likes, and
  rendered in another — and your game adds what its things mean.
- **Assets** — a registry of textures, atlases, shaders, scenes, tilemaps, prefabs and fonts, built
  into artifacts by `zig build`; every asset, sprite and tagged entity named in generated code, so a
  rename breaks the build instead of the game.
- **The editor** — a dockable scene view with a gizmo, grid, multi-selection, undo, a hierarchy with
  drag-to-reparent, an inspector, a tile brush, prefab placement, and prefabs edited with every
  instance following; play the scene with your game's own code without saving; build, run and export
  the project; and keep it open while you change the game's code — it reloads the game when it is
  rebuilt, and a game being played carries on where it was on its new code, unless its state's layout
  changed.
- **Projects** — a generator for new ones; each builds its game, a packaged app to ship, and runs
  the editor on itself.

## Requirements

- **Zig 0.17.0.**
- **A Vulkan driver.** On macOS, the [LunarG Vulkan SDK](https://vulkan.lunarg.com/) with
  `VULKAN_SDK` set, for development builds and the validation layers. An exported macOS app bundles
  MoltenVK and needs nothing installed. On Windows and Linux, the system's Vulkan loader.

Shaders are compiled by a GLSL compiler built from source, so no shader tools need installing.

## Start a game

```sh
git clone https://github.com/frandberg/egg-9
cd egg-9
zig build new-project -- ../my-game --name=MyGame
cd ../my-game
zig build run        # the game: an empty window
zig build editor     # the editor, on this project
```

Or from the editor: `zig build editor` in egg-9 opens on a welcome when no project has been opened
yet, and **New project** there makes one, builds it and opens it. The editor is one program for every
project; **Open project** switches in place.

A project depends on its egg-9 checkout by path, so keep the checkout where it is. What it holds:

```
my-game/
  build.zig            one call: egg9.project.add
  build.zig.zon        egg-9, by path
  project.zon          the game's name, bundle identifier, registry and first scene
  src/root.zig         the program: the game on its platform, its window and its start scene
  src/game/root.zig    the game's module: exports Game
  src/game/Game.zig    the game: its declaration and callbacks
  assets/registry.json every asset the game uses
  assets/scenes/       scenes, edited in the editor
  .gitignore           the build's outputs
```

In a project:

| Command | |
|---|---|
| `zig build run` | build and run the game |
| `zig build editor` | build and open the editor |
| `zig build export --prefix <dir>` | package the game to ship (a `.app` with MoltenVK on macOS) |
| `zig build asset-reg -- add --texture=textures/hero.png --color-space=srgb` | register an asset (`list`, `set`, `remove` too) |
| `zig build game-library` | build the game as a library, which the editor reloads |

From the editor, **Game → Build** (Ctrl+B, Cmd+B on macOS), **Game → Run** (Ctrl+R, Cmd+R) and
**File → Export** do the same.

## The example

`examples/platformer/` is a small platformer made the same way — a player, crates, coins, a
tilemap, lights and a sign — and is the best place to see how a game uses the engine:

```sh
cd examples/platformer
zig build run
zig build editor
```

## Documentation

- **The API reference**: `zig build docs` in this repository, then
  `python3 -m http.server -d zig-out/docs` and open <http://localhost:8000>. It covers the engine and
  the app contract a game implements.
- **How the code is organised and why**: the `CLAUDE.md` files beside the code — the root one first.

## Working on egg-9

The root build is the engine's: its tools, its tests and the editor, no game. The editor is one
program for every project: it opens, makes and switches projects itself.

| Command | |
|---|---|
| `zig build test` | every test that needs no GPU |
| `zig build test-gpu` | the Vulkan backend against a real headless device |
| `zig build test-golden` | rendering compared against reference images |
| `zig build editor -- examples/platformer` | the editor, built from your checkout, on a project |
| `zig build test-project` | a generated project and every example, built against this checkout |
| `zig build bench-physics --release=fast` | the physics benchmark |

## Roadmap

In the order the pieces unblock each other:

1. **Rendering on its own thread.** Uploads already run apart from frames; what remains is
   per-thread transfer command pools and how an app's update and render hand off.
2. **Streaming and eviction** — deciding when to load and unload, with destruction deferred to frame
   completion rather than a device stall, and scenes requested asynchronously, a callback saying when
   one has loaded.
3. **Audio** — an audio interface beside the GPU's, a platform backend behind it, sound assets, and
   one-shots, music and positioned sound for games.

Then, per area, as a game needs them:

- **The live world**: configured at compile time — which systems a world has, and whether its
  entities are placed by 2D or 3D transforms, one kind per world (a system that only reads a
  placement takes a `Mat4`, never a `Mat3`); several worlds drawn into one frame, each group rendered
  in turn or a list of a group and a camera; its drawables re-resolved when the assets they came from
  are reloaded (`Assets.revision`), which a world does not support yet.
- **Animation**: a system of its own (`animation/`), results carried by the world; parameters named by
  ids generated into `asset_names`, typed per kind, rather than an app's struct; an animator perhaps
  an asset of its own, shared by entities.
- **Cameras**: a camera as a union of kinds when perspective arrives — the world's, the scene's
  camera component and its file format with it.
- **`anytype` APIs reworked into real types**: physics' debug drawer (`Simulation.debugDraw`), the
  animators' parameters (`AnimatorSet.set`), the renderer's pipeline cache (`findOrCreate`).
- **Scenes**: prefab variants; adding, removing or moving an entity in one instance; per-field
  overrides.
- **Entity collections**: named, ordered lists of a scene's entities — every coin of a level — so
  code can treat them as one when it wants and still name each by its tag. Build and editor data
  only: the runtime never asks what collection an entity is in, so neither the scene file nor
  `scene.Scene` holds them.
  - **A file of their own, paired with its scene through the registry**: the scene's entry gains an
    optional `collections` path — no artifact, never loaded. In it, each collection an array of
    entity uuids in authored order; an entity may be in any number of them.
  - **The generated names** gain `<scene>_collections`, an `[N]EntityUuid` per collection in that
    order, each member's tag in its doc comment; members keep their own tags, freely named. The build
    fails, naming the problem, on a uuid the scene lacks, a name that is no identifier or is used
    twice, or an entity listed twice in one collection.
  - **The editor keeps them in step**: add to and remove from a collection, rename one, reorder its
    members; delete and cut take an entity out of every list, and a duplicate joins its original's
    collections (a paste from the clipboard joins none); undo, unsaved and revert cover both files;
    a stale uuid is dropped with a warning when a scene opens. Saved one file after the other, so a
    crash between them can leave a stale uuid, which the build names and the next save clears.
  - **First version**: entities authored in the scene, not an instance's inner entities; membership
    given by a prefab later.
- **Physics**: rotation (contact points, inertia), queries through the broad phase for large worlds,
  interpolated rendering between fixed steps, crush reporting.
- **The editor**: mixed values in a multi-selection; a brush that grows a
  map; a free camera during play.
- **Light**: shadows; spot and area lights.
- **Text**: wrapping; strings from assets; multi-channel fields for sharp corners at large sizes;
  shaping beyond pair kerning; outlines and glow.
- **3D**: the renderer, physics and editor grow a third dimension.
- **Platforms**: Windows and Linux run and fixed; CI.

## Known gaps

- Only run on macOS so far.
- No audio yet.
- Reloading the game's code keeps a playing game's state only while the state's layout is unchanged;
  a field added or retyped starts play again.

## Licence

MIT — see [LICENSE](LICENSE). The bundled fonts keep their own licences, each in a file beside the
font: Inter under the SIL Open Font License, and the Lucide icons the editor uses under ISC.
