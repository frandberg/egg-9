# examples/landscape/

A large terrain to walk across and fly over: a project like any other (root `CLAUDE.md`, Build & run),
on egg-9 by path, built by `egg9 build examples/landscape <step>` and by `zig build test-project` with
the other examples. What the 3D renderer's detail is exercised on — levels and clusters on meshes that
reach from under the camera to the horizon — as the courtyard is for 3D at a room's size: nothing here
is written for it alone.

- **The game walks the tagged `player` in first person, as the courtyard's does**, its speeds its own
  (`src/game/Game.zig`); F2 flies the camera instead, fast (`engine.camera.Fly3D`), to see the whole
  terrain from above; F1 draws the physics; F3 logs what the last frame cost — each pass's time on the
  GPU (`Renderer3D.Options.measure`) and what it drew, by levels and by clusters. The walk is a copy of
  the courtyard's, each example a game of its own: how a walk feels is a game's call.
- **Its models are generated, not modeled** (`assets/meshes/`), made once and committed as `.glb`s:
  - `terrain.glb` — 512 m across, a 256×256 grid of 131 072 triangles in one primitive: rolling hills
    of value noise, a gentle bowl round the spawn, ridges rising toward the edges. One submesh, so its
    clusters are drawn fine underfoot and coarse at the far ridges at once, which no one level can be.
    Registered twice, as the mesh it draws and as a collision mesh (`terrain_shape`), so what is walked
    on is what is drawn.
  - `boulder.glb` — an icosahedron split five times, 20 480 triangles, pushed in and out by noise and
    flattened underneath: above the size a submesh is cut into clusters at.

  Plain colors, no textures: what is under test is the geometry. Regenerating them is replacing them:
  any glTF tool edits them, and the scene's boulders sit on the terrain's heights as generated.
- **Its scene** (`assets/scenes/landscape.json`, `"format":"egg9.scene3d"`): the terrain with its
  collision mesh, 300 boulders scattered across it at random scales and turns, each a static sphere
  body, a sun casting the shadow over 80 m, the player's kinematic capsule at the center, a camera, and
  a daylight environment. The editor edits it (`zig build editor -- examples/landscape`).
