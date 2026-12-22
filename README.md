# egg-9

A personal project: I'm building a game engine from the ground up to learn how one works — the
GPU backend, the renderer, physics, assets, an editor, and how they fit together — and to make games
with it along the way.

It's written in Zig, on Metal and Cocoa, for macOS. A game is an app: it declares the window it draws to,
gets callbacks, and builds its world from scenes of components laid out in the editor. Rendering is
explicit rather than a scene graph: a game draws what it wants each frame.

It is early, changes often, and runs on macOS; Windows and Linux, on Vulkan and GLFW, are the
`vulkan-glfw` branch's. Choices are written down beside
the code, in the `CLAUDE.md` files, with the alternatives and why they lost — which is half of what
there is to learn here.

## What's in it

- **The GPU** — one interface, on Metal. Bindless textures and samplers, buffers reached by address,
  uploads on a queue of their own, nothing freed while the GPU may use it, compute and mesh shaders;
  shaders are written once, in GLSL, and converted for Metal at build time.
- **Windows** — through Cocoa, whose run loop calls the game's frames as the display is ready for
  them.
- **Frames** — your game steps at its own fixed rate and is drawn at the display's: every frame,
  between steps as well as on them, the engine's worlds drawing what moved blended from where it was
  as the step began — smooth on a 120 Hz screen for a 60 Hz game, and timed by when the display shows
  each frame.
- **Rendering** — depth-sorted sprites, each a named sprite of an atlas or a whole texture, with
  per-quad filtering, view culling and growing capacity;
  tiled parallax backgrounds; tilemaps; lines; rectangles and circles, filled or outlined, their
  edges smooth at any size; a screen layer for HUDs, anchored to the output's corners and scaled
  with the display; text with shadows; sprites animated by an animator — an asset shared by every
  entity of a kind, Aseprite frame tags as its states, transitions on bool, float and trigger
  parameters your game sets by ids generated typed by kind.
- **Rigs** — 2D cutout animation, as Spine and DragonBones do it: bones with sprite parts on them,
  stretched, squashed and sheared — or, before any art exists, shapes in one color: capsules, rounded
  boxes and eggs, tapering and overlapping at the joints, loaded and drawn by the game as they are and
  swapped for sprites later; mesh parts bent by up to four bones a vertex, their weights given
  or worked out from the bones; clips of their own with eased keys, deform keys and events, fitted to
  your game's timings and faded into each other, played on layers — an attack over a walk, limited to
  the upper body by a mask of bones, weighted, replacing or adding, each on its own clock and drawing
  its own slots in order; weapons swapped or added in code, a blade's tip read
  where it is drawn; slots grouped into one silhouette — outlined round the whole, shaded away from the
  light — in the world or the rig's own frame — edged where a limb lies over the body, each limb toned
  and casting its shadow, a clip changing the light and each limb's look per pose — in the rig's draw
  order, while a head or a weapon keeps the outline drawn into its art. Drawn batched with
  sprites.
- **Light** — point lights over an ambient level, normal-mapped sprites, unlit quads, bloom, exposure
  and Reinhard or ACES tonemapping. Off by default, and exact when off.
- **3D** — meshes baked at build time from glTF, their tangents made by MikkTSpace where a normal map
  needs them, ordered for the GPU's caches and simplified into levels of detail by meshoptimizer — and
  a large mesh cut into a hierarchy of clusters; a
  forward renderer with glTF's metallic-roughness materials, normal and occlusion maps, detail maps
  laid over a mesh up close — a scanned ground sharp underfoot — a sun casting one filtered shadow map, point lights, bloom, exposure and tonemapping, each submesh
  culled by its box and drawn at the coarsest level of detail that strays no more than a pixel — a
  large one cluster by cluster, chosen and culled on the GPU each frame and drawn by mesh
  shaders, fine near the camera and coarse far from it at once, each triangle or cluster shown in a color of its own to see
  it; point
  lights culled to clusters of the view, so a scene holds hundreds; each pass timed on the GPU; drawn at four samples, a masked material's edge smoothed by its coverage, and
  lines over it smooth at their edges; 3D scenes of meshes, lights, cameras and bodies, loaded into a live 3D world; a
  fly camera; edited in the editor's 3D view.
- **Text** — fonts baked at build time into distance-field pages with kerning; sharp at any size,
  and fading cleanly when zoomed out.
- **Physics** — our own, in 2D and 3D. In 2D, circles and boxes that turn, sort-and-sweep and SAT
  with contact points, a sequential-impulse solver with sub-steps, speculative contacts and a face's
  two points solved together, forces, torques and impulses, sensors, one-way platforms, a
  `moveAndSlide` character controller, rays and shape casts, and a debug view. In 3D, spheres,
  capsules, boxes and a level's triangles baked from glTF as a collision mesh, a dynamic tree, GJK and
  separating axes, the same solver with friction at each contact's patch and its pushes kept across
  steps so stacks stand, islands that sleep, a character controller that climbs steps and keeps to
  ramps, rays and shape casts, and a debug view drawn as lines.
- **Audio** — a game declares it and is handed an audio interface: sounds, voices playing them with
  volume, pitch, fades and looping, buses made at run time — each with its volume, mute and pause, over
  everything under it — and a listener a placed voice is heard from, attenuated by its distance and
  panned by its side. Our own mixer in portable Zig, at 48 kHz stereo, played through Core Audio's
  default output and following the system's device; silent, and still running, headless or with no
  device. Sounds are registered like any asset and baked from WAV or Ogg Vorbis, loaded and played in a
  call each, and replaced when a build changes them. In a scene, an entity's sound source plays from
  where the entity is, in a 2D world as in a 3D one.
- **Input** — keys by their place, the mouse, and gamepads: each connected pad known by a handle of
  its own, several at once, its buttons named by where they sit on the standard layout and its family
  said for glyphs, rumbled through two motors. A game names its actions — move, jump — and binds them
  to keys, buttons and sticks as data, reading every device or one player's pad. Pads through Apple's
  GameController framework.
- **Scenes** — entities as components (transform, sprite, body, tilemap, text, shape, light, camera,
  sound source…)
  saved as readable JSON, beside settings a scene has one of — its environment, clear color,
  backdrops, gravity and starting camera; tags that name entities for your code, checked at build
  time; prefabs of several entities, nested in each other, with per-component overrides on any entity
  of an instance; parents; a HUD as screen entities anchored to a corner; collections — named,
  ordered lists of a scene's entities, every coin of a level, generated as arrays beside each
  entity's own name and kept in step by the editor. A scene is loaded and
  spawned into the engine's systems in a call each, your game keeping its entities as it likes, and
  rendered in another — and your game adds what its things mean. A level can load behind the one
  being played: requested, polled each update, and spawned once it and everything it draws is ready.
- **Assets** — a registry of textures, atlases, shaders, scenes, tilemaps, prefabs, animators, fonts,
  meshes, collision meshes and sounds, built
  into artifacts by `zig build` — images baked into textures with their mip levels, uploaded as they
  are read; every asset, sprite and tagged entity named in generated code, so a
  rename breaks the build instead of the game. Loaded through Zig's `std.Io` — read and parsed on
  its threads, or within the call on a single thread — and freed once the last owner lets go, with
  no stall.
- **The editor** — 2D and 3D scenes in a dockable scene view with a gizmo, grid, multi-selection, undo,
  a hierarchy with drag-to-reparent, an inspector; a 3D scene flown through, orbited, picked by its
  triangles and its meshes dropped where they land; a tile brush, animators edited in the inspector with every entity
  they animate following, sound sources shown by how far they carry and sounds heard from the Assets panel, prefab placement, and prefabs edited with every instance following; rigs built in a tab of their own — bones added, dragged by joint and end and mirrored side to side, shapes on them, posed by dragging a hand or a foot through ik, test poses and reference images kept beside the rig, a ruler in heads and a silhouette preview — and autosaved; play the scene with your game's own code without saving; build, run and export
  the project, a game played heard on a bus of the editor's own that its pause and stop hold; and keep it
  open while you change the game's code — it reloads the game when it is
  rebuilt, and a game being played carries on where it was on its new code, unless its state's layout
  changed.
- **Projects** — a generator for new ones; each builds its game, a packaged app to ship, and runs
  the editor on itself.

## Requirements

- **Zig 0.17.0.**
- **macOS 15 and an Apple-silicon Mac** for Metal, and Xcode or its command line tools, which the
  Metal bindings are generated from. An exported app needs nothing installed.

Shaders are compiled and converted by tools built from source, so no shader tools need installing.

## Start a game

```sh
git clone https://github.com/frandberg/egg-9
cd egg-9
zig build new-project -- ../my-game --name=MyGame
zig build editor -- ../my-game   # the editor, on the new project
```

`zig-out/bin/egg9 build ../my-game run` runs the game: an empty window. Or from the editor:
`zig build editor` in egg-9 opens on a welcome when no project has been opened yet, and **New
project** there makes one, builds it and opens it. The editor is one program for every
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

A project builds with the editor's build tools — the shader compiler, the font baker, the registry
tool — which the editor installs beside itself and passes to every build it runs. Outside the editor,
`egg9`, installed beside it (`zig-out/bin/egg9` in egg-9), runs a project's steps the same way:

| Command | |
|---|---|
| `egg9 build <project> run` | build and run the game |
| `egg9 build <project> export --prefix <dir>` | package the game to ship, as a `.app` |
| `egg9 build <project> asset-reg -- add --texture=textures/hero.png --color-space=srgb` | register an asset (`list`, `set`, `remove` too) |
| `egg9 build <project> game-library` | build the game as a library, which the editor reloads |

From the editor, **Game → Run** (Cmd+R) and **File → Export** do the same. The
editor keeps the game and its assets built while a project is open, rebuilding them as their sources
change, and loads each rebuild.

### Capturing frames

A running game writes what it presents to PNGs — for reviewing gameplay and UI without watching the
window. With no code, from the environment it is started with:

```sh
EGG9_CAPTURE_DIR=shots EGG9_CAPTURE_EVERY=30 ./zig-out/bin/MyGame
```

writes every 30th frame presented to `shots/frame-000001.png`, `frame-000002.png`, …, the directory
made if it is not there. From the game itself, at the moments it chooses — a script feeding it input,
say — `onUpdate` returns `.{ .capture = .{ .path = "shots/menu.png" } }`, and the next frame
presented is written there. Either is the game's first window at its size in pixels, 8-bit sRGB RGBA;
playing in the editor, a capture the game asks for is its viewport. Only frames presented are
captured: none while the window is off screen — minimized, or the screen locked. Every capture is
compressed; `EGG9_CAPTURE_COMPRESSION=none` writes the pixels as they are instead — files of four bytes
a pixel, written about seven times as fast by a debug build, whose compression takes about a second a frame
at 2560 × 1440.

### Running headless

Any game runs with no window — from a shell over SSH, in CI, with the screen locked — still drawing
every frame, into offscreen images the size of its windows, which the captures above write. The same
binary, with no rebuild: install the game, then start it with `EGG9_HEADLESS` set.

```sh
egg9 build <project> install
EGG9_HEADLESS=fast EGG9_HEADLESS_FRAMES=300 EGG9_CAPTURE_DIR=shots EGG9_CAPTURE_EVERY=30 \
    <project>/zig-out/bin/MyGame
```

runs 300 frames as fast as they go, writes ten of them to `shots/` and exits. `EGG9_HEADLESS=1` runs at
the game's own pace instead, a step's time each frame; `fast` advances the game exactly one step a
frame on a simulated clock, so two runs step alike whatever the machine. With no
`EGG9_HEADLESS_FRAMES` the game runs until it quits or is interrupted. Headless, the game gets no
input but what it makes itself, and a clipboard of its own. `EGG9_HEADLESS_SCALE=2` draws it as a window
on a Retina display shows it — twice the pixels, the same world in view, the UI at the same size —
where the default, 1, is a window on a display of scale 1. `EGG9_HEADLESS_DRAW=captures` draws only
the frames the captures write, and the last, so the final state is drawn: every other frame still
runs its steps — the game plays exactly as it does drawing every frame, and its captures are the same
images under the same numbers — but neither draws nor waits for the GPU, which is most of a run's time
when the game's frames are heavy to draw. `all`, the default, draws every frame.

## The examples

[egg9-examples](https://github.com/frandberg/egg9-examples) is one project made the same way, and the
best place to see how a game uses the engine. Its scenes are `level`, a small platformer — a player,
crates, coins, a tilemap, lights and a sign — and `courtyard`, a 3D one: glTF models — pillars, crates
and glowing orbs under an evening sun — to walk around in first person, W, A, S, D with the right mouse
button held to look, Space to jump and F1 to see its physics, and to edit in the editor's 3D view.
Clone it beside egg-9:

```sh
git clone https://github.com/frandberg/egg9-examples ../egg9-examples
zig build editor -- ../egg9-examples              # in egg-9: the editor, on the examples
zig-out/bin/egg9 build ../egg9-examples run      # the game, on the level
```

It names egg-9 by URL; the editor and `egg9` build it against the egg-9 they were built from.

## Documentation

- **The API reference**: `zig build docs` in this repository, then
  `python3 -m http.server -d zig-out/docs` and open <http://localhost:8000>. It covers the engine and
  the app contract a game implements.
- **How the code is organized and why**: the `CLAUDE.md` files beside the code — the root one first.

## Working on egg-9

The root build is the engine's: its tools, its tests and the editor, no game. The editor is one
program for every project: it opens, makes and switches projects itself.

| Command | |
|---|---|
| `zig build test` | every test that needs no GPU, and the sources' formatting |
| `zig build test --fuzz=1M --release=safe` | the same, with the fuzz tests' inputs searched for a failure |
| `zig build test-gpu` | the Metal backend against a real headless device |
| `zig build test-golden` | rendering compared against reference images |
| `zig build test-audio` | the audio output on this Mac's real default output, playing silence |
| `zig build editor -- ../egg9-examples` | the editor, built from your checkout, on a project |
| `zig build test-project` | a generated project and the examples, built against this checkout |
| `zig build bench-physics --release=fast` | the physics benchmark |

## Roadmap

Per area, as a game needs them:

- **Audio**: music streamed rather than loaded whole (a three-minute stereo track is about 31 MB in
  memory today), behind the same sound handle; effects on a bus — a filter, a reverb; 3D sound — a
  head-related panner in place of today's left-right one, and doppler from a voice's velocity — behind
  the placement a voice already has; more output channels than two; FLAC and MP3 when a game needs
  them; a voice taken from a quieter one when every voice plays, where a full mixer refuses a play by
  name today.
- **Input**: the game UI driven by a gamepad — focus moved between widgets, confirm and back; the
  device last used, for button prompts; a pad's lights, battery, adaptive triggers, motion and
  touchpad, each as a game asks for it; a single analog action — a throttle on a trigger.
- **The live world**: configured at compile time — which systems a world has — where `World2D` and
  `World3D` are two types today (a system that only reads a placement takes a `Mat4`, never a `Mat3`); several worlds drawn into one frame, each group rendered
  in turn or a list of a group and a camera; its drawables re-resolved when the assets they came from
  are reloaded (`Assets.revision`), which a world does not support yet.
- **Textures**: BC4 for a font's distance page, should a page grow large enough to want half its
  bytes; a compressed format for a platform without BC7, chosen by the build for its target.
- **Loading**: streaming a large world's regions around the camera, by the app or the world, on
  `SceneLoad` and counted loads; assets kept past their last owner, under a memory budget, once a game
  switching back and forth between levels shows it reloads too much (until then an asset is freed at
  its last unload).
- **Scenes**: prefab variants; adding, removing or moving an entity in one instance; per-field
  overrides; collections of an instance's inner entities, and membership given by a prefab.
- **Physics**: in 2D, queries through the broad phase for large worlds (a dynamic tree; `bench-physics`
  times the cases it would change) and contact impulses carried across steps; in 3D, convex hulls and
  compound bodies, a face's points solved together for stiller tall stacks, and for scenes of tens of
  thousands of moving bodies a moving tree rebuilt each step and pairs kept across steps (`bench-physics`
  times them); in both, joints, crush reporting, and
  stepping on threads once a measured scene needs it.
- **The editor**: mixed values in a multi-selection; in 3D, mesh thumbnails, orthographic top, front
  and side views, snapping to surfaces and a depth-tested grid; a brush that grows a
  map; a free camera during play; Play started through `SceneLoad`, so the editor stays live while a
  level loads.
- **Rendering**: a renderer recording on a thread of its own, so its culling, sorting and recording
  overlap the next update — the renderer's choice, not the engine's: `Renderer2D` keeping a
  double-buffered copy of its drawables and its own thread. The backend's part is a transfer command
  pool per recording thread. A frame left undrawn when nothing moved, for an idle editor; a camera
  turned by the mouse at the display's rate rather than the step's, for a first-person game;
  multisampled targets kept in tile memory alone on Apple GPUs, for a target whose samples are never
  stored.
- **Light in 2D**: shadows; spot and area lights; normal maps for a sprite that is a whole texture.
- **Rigs**: in the editor's rig document, clips next — a rig's clips opened, scrubbed, a key nudged
  and played back at once — then a timeline of keys and easing, meshes and their weights painted, groups
  and masks edited, a reference image moved by dragging it; a
  group's look set per instance by the game — a team's outline — with ids generated for
  groups; a group lit by the scene's lights; outlines wider than eight pixels, through a distance field.
- **Text**: wrapping; strings from assets; multi-channel fields for sharp corners at large sizes;
  shaping beyond pair kerning; outlines and glow.
- **3D**: prefabs in 3D scenes; skeletal animation; translucent materials, which the baker
  refuses by name today; a screen layer in the 3D renderer; instancing a mesh drawn many times; levels of
  detail in the order the work goes (compute, a rigid mesh's clusters baked, and their cut chosen,
  culled by the view and drawn by mesh shaders on the GPU are in): clusters culled against a depth
  pyramid of what the last frame drew, and by facing; then deforming meshes.
- **Light in 3D**, in this order — what costs least for what it shows first, measured on a heavy
  scene — each effect with a raster path that runs everywhere and, where the device can trace rays, a
  traced one over it, the shader reading the effect the same either way:
  1. a depth prepass, so a pixel is shaded once whatever lies behind it, on a GPU that shades as it
     rasterizes — measured there first: an Apple GPU already shades a pixel once, and gains nothing (the
     GPU's time per pass, `bench-render`, and lights culled to clusters are in);
  2. light that reads as real for little: an ambient from the sky and the ground, image-based light
     from an environment prefiltered when it is baked, and ambient occlusion in screen space;
  3. storage images, and layered and cube targets in the GPU interface (compute pipelines and passes,
     indirect draws and buffers the GPU writes are in);
  4. TAA — a jittered camera, motion vectors and a history — for what four samples leave: a
     highlight's shimmer, an edge brighter than white, a shadow's stairs; and with it a frame drawn at
     part of the output's size and brought up to it (MetalFX's upscaling on Metal);
  5. spot lights, and the clusters' lists made on the GPU;
  6. shadows for every light: cascades for the sun, the far ones drawn every few frames, an atlas for
     spot and point lights under a per-frame budget, static casters' maps kept, and contact shadows in
     screen space for what the maps are too coarse to hold;
  7. reflection probes captured at run time, with reflections traced in screen space over them;
  8. indirect light from a volume of probes, a few relit from cube captures each frame;
  9. ray tracing where the device has it — acceleration structures, a mesh's built at its load and a
     group's each frame, and ray queries from GLSL — Metal's own;
  10. traced shadows, reflections and indirect light, each over the raster path above it, under a
     budget of rays a frame.
- **Testing**: the other formats fuzzed as they earn it — the font layout, collections, the
  registry, and a scene's round trip, which needs values made from the components' types.
- **Platforms**: on the `vulkan-glfw` branch, Windows and Linux run and fixed, frames timed by when
  they are shown where a driver says (Vulkan's present timing), and Vulkan given what Metal has — the
  GPU's time per pass, compute, clusters and mesh shaders where a device has them; CI. iOS, after
  the app contract learns its lifecycle — sent to the background, where it may not use the GPU, its
  scenes, memory warnings, and ended by the system without its `deinit` — on a driver UIKit's run
  loop calls.

## Known gaps

- macOS alone on `main`. Windows and Linux are the `vulkan-glfw` branch's, not yet run on either;
  its Vulkan refuses the GPU's time per pass and compute by name, and draws a large mesh by its
  levels.
- Audio holds every sound whole in memory, music too, and pans between two speakers by side alone: no
  streaming, effects, head-related 3D sound or doppler yet.
- Reloading the game's code keeps a playing game's state only while the state's layout is unchanged;
  a field added or retyped starts play again.

## License

MIT — see [LICENSE](LICENSE). The bundled fonts keep their own licenses, each in a file beside the
font: Inter under the SIL Open Font License, and the Lucide icons the editor uses under ISC.
