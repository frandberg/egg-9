# examples/courtyard/

A small 3D scene to fly around: a project like any other (root `CLAUDE.md`, Build & run), on egg-9 by
path, built by `egg9 build examples/courtyard <step>` and by `zig build test-project` with the
platformer. What the 3D renderer, `World3D` and the mesh pipeline are exercised on, as the platformer is
for 2D: nothing here is written for it alone, and a feature it needs scaffolding for is a missing engine
API.

- **The game is engine calls**: `src/game/Game.zig` loads its start scene into an `engine.World3D` drawn
  by a `Renderer3D` of its own, and flies the world's camera with `engine.camera.Fly3D` — W, A, S, D
  along the view, Q and E down and up, the right mouse button held to look, Escape to quit.
- **Its models are plain shapes in glTF** (`assets/meshes/`): a stone ground, a crate with a normal map
  and no tangents — MikkTSpace makes them at bake — a pillar of a plain colour, and an orb glowing past
  bloom's threshold (`KHR_materials_emissive_strength`). Each `.gltf` names its buffer and images beside
  it, so the build re-bakes it when any of them changes. Any glTF tool edits them.
- **Its scene is a 3D scene file** (`assets/scenes/courtyard.json`, `"format":"egg9.scene3d"`): the
  pillars, crates and orbs — each orb a point light — a sun casting the one shadow, the starting
  camera, and an environment of an evening ambient, ACES and some bloom. **The editor edits it**
  (`zig build editor -- examples/courtyard`) in its 3D view (`editor/CLAUDE.md`, the 3D view): flown
  through, picked, moved by the gizmo, meshes dragged in from the Assets panel, and played.
