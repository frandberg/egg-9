# examples/courtyard/

A small 3D scene to walk around: a project like any other (root `CLAUDE.md`, Build & run), on egg-9 by
path, built by `egg9 build examples/courtyard <step>` and by `zig build test-project` with the
platformer. What the 3D renderer, 3D physics, `World3D` and the mesh pipeline are exercised on, as the
platformer is for 2D: nothing here is written for it alone, and a feature it needs scaffolding for is a
missing engine API.

- **The game is engine calls plus how a walk feels**: `src/game/Game.zig` loads its start scene into an
  `engine.World3D` drawn by a `Renderer3D` of its own and walks the tagged `player` in first person — the
  right mouse button held to look, W, A, S, D along the ground where it faces, Space to jump, falling by
  the scene's gravity, the camera at its eyes, Escape to quit. Its body is a kinematic capsule slid
  through the level (`World3D.moveAndSlide`), stepping up 35 cm and kept on what it walks down, and
  pushing a crate it walks into by handing it its speed, each step after the world's update so a frame
  between steps draws the walk and the camera from where they were; F1 draws the physics (`World3D.drawDebug`) —
  its own capsule round the eyes among it. Speeds, the jump and the eye height are the game's, as a
  platformer's feel is. A scene with no player, one the editor plays, is flown with
  `engine.camera.Fly3D`.
- **Its models are plain shapes in glTF** (`assets/meshes/`): a stone ground, a crate with a normal map
  and no tangents — MikkTSpace makes them at bake — a pillar of a plain color, and an orb glowing past
  bloom's threshold (`KHR_materials_emissive_strength`). Each `.gltf` names its buffer and images beside
  it, so the build re-bakes it when any of them changes. Any glTF tool edits them.
- **The ground collides as its own triangles**: `ground.gltf` is registered twice, as the mesh it draws
  and as a collision mesh (`ground_shape`, `asset-reg -- add --collision-mesh=`), baked from the same
  model, so what is walked on is what is drawn.
- **Its scene is a 3D scene file** (`assets/scenes/courtyard.json`, `"format":"egg9.scene3d"`): the
  pillars, crates and orbs — each orb a point light — a sun casting the one shadow, the starting
  camera, and an environment of an evening ambient, ACES and some bloom. The ground's body is the
  collision mesh; each pillar a static box the size of its mesh, set on its base, and each crate a
  dynamic one, which falls, tumbles and is pushed — one stands on its neighbor; four walls with a body
  and no mesh close the ground's edge; the player is a capsule 1.8 m tall, its feet at its
  entity's position. **The editor edits it** (`zig build editor -- examples/courtyard`) in its 3D view
  (`editor/CLAUDE.md`, the 3D view): flown through, picked, moved by the gizmo, meshes dragged in from
  the Assets panel, its colliders outlined, and played.
