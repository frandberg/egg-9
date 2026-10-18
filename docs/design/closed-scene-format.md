# Design sketch: a scene format the engine closes

**Status: sketch, 2026-10-18. Not decided in detail, not started.** Written to come back to once the
app contract (`docs/design/app-is-the-game.md`) has settled. What is decided is the direction: a
scene holds only component types the engine defines. Everything under "Shape" and "Open questions" is
a proposal.

## Why

Today an authored entity is a uuid plus components from a set **the game declares**
(`pub const Components` on the game, `scene.Scene(Components)`): the engine's standard components
beside the game's own (`Role`, `Spin` in the sandbox). That was the 2026-10-12 decision, made so the
editor could know the engine's components by type and edit the rest by reflection.

What it costs:

- **The format is the engine's, but the vocabulary is each game's**, so no tool can read a scene
  without the game's code. One editor binary per game; "scene schema export" was on the list only to
  paper over that.
- **The game carries an editor contract.** `Components` sits on the app type because the editor finds
  it there (`editor/src/components.zig`), and the editor finds the engine's components among the
  game's by type (`componentOfType`), with compile errors for a game missing a transform or sprite.
- **A scene file means nothing on its own.** `"role": "coin"` is readable only by the game that
  declared `Role`.

The direction instead: **the engine decides which components a scene may hold.** A game's own data
still has to live somewhere, so the closed set needs one component that carries it, in a shape the
engine defines.

## Shape (proposed)

### The fixed set

The standard components stay what they are, each owned by the system that consumes it:
`scene.Transform`, `scene.Name`, `renderer2d.sprite.Sprite`, `renderer2d.tilemap.Tilemap`,
`physics.BodyDesc`, `physics.tilemap.TilemapCollider`. A new engine system's component is an engine
change, on purpose.

### Game data: a kind with typed fields, defined in data

Prior art: LDtk's entity definitions, Tiled's custom properties, Godot's metadata. The proposal follows
LDtk, the strictest of the three:

- **A project declares its entity kinds in an asset** (say `kinds.json`, registered like any asset):
  each kind a name and a list of typed fields with defaults.
  ```json
  { "kinds": [
      { "name": "player" },
      { "name": "coin" },
      { "name": "hazard", "fields": [ { "name": "spin_speed", "type": "f32", "default": 0 } ] }
  ] }
  ```
- **An entity has at most one `Kind` component**: the kind's name and its field values. On disk:
  `"kind": { "name": "hazard", "fields": { "spin_speed": 3 } }`.
- **Field types are a closed list too**: bool, integers, f32, string, enum (with its values listed in
  the definition), `Vec2`, `Color`, asset handle, entity uuid. That is the authored-value vocabulary
  the serializer already supports, minus nested structs.
- **The build validates scenes against the kinds**, the way it validates tilemaps today: an unknown
  kind, a missing or ill-typed field is a build error naming the entity.
- **The game gets types back through generated code**, as it gets `asset_names` today: the build
  emits a `Kind` enum and one field struct per kind, so building the live world is
  `switch (entity.kind) { .hazard => |h| h.spin_speed, … }`, with typos as compile errors.

So the schema lives in project data, not in game code, and the editor reads it like any other asset.

### What changes

- **`engine.scene`**: the storage stays generic (`Scene(Components)` as a mechanism, tested with test
  components), and the engine fixes one set on top of it. The set names every system's components, so
  it cannot sit in `scene/` without importing sideways. It needs a home above the systems (see open
  questions).
- **The scene format** goes to version 3: `role`/`spin` become a `kind`. `level.json` is migrated by
  script and checked byte-stable after a save.
- **The editor** loses `componentOfType` and the `Components` check. It knows every component by
  type, and edits a `Kind` from the kinds asset: a kind picker, then a typed widget per field. It
  could open **any** project's scenes without that project's code. Play still needs the game, so a
  play build stays per game.
- **The game** declares no `Components`. It reads `Kind` while building its live world, as it reads
  `role` and `spin` now.
- **"Scene schema export"** leaves the next-priorities list: the kinds asset is the schema.

### The sandbox, migrated

| today | after |
|---|---|
| `role: .player` | `kind: player` |
| `role: .coin` | `kind: coin` |
| `role: .hazard`, `spin: { speed: 3 }` | `kind: hazard { spin_speed: 3 }` |
| `scene_types.Components`, `Role`, `Spin` | gone; `kinds.json` and generated `Kind` |

## Open questions

- **Where the fixed set lives.** It names `renderer2d`'s and `physics`' components, so it sits above
  both. One answer is a subsystem of its own, `engine/authoring/` ("what a scene may hold"), consuming
  the others the way an app does. The engine root cannot hold it: a facade re-exports, and does not
  define.
- **One kind per entity, or several?** One keeps "what is this" a single answer. Several (traits)
  would let a spinning coin be `coin` + `spin` without a new kind, at the cost of the
  one-component-per-type rule for kinds.
- **Kinds and prefabs.** A kind is a schema; a prefab is an authored template (components with
  values). Prefabs are next on the scenes list, and probably reference a kind rather than replace it.
  Settle both together.
- **Generated code or plain lookups.** Generating the `Kind` types needs the build to read the kinds
  asset at configure time, as `assetNames` reads the registry. The alternative, string lookups at
  load (`kind.field(f32, "spin_speed")`), is simpler and loses the compile errors.
- **Lists in fields** (a patrol path, a loot table): `BoundedArray` of a field type, or an asset.
- **Engine-known kinds?** A camera start or spawn point might want a standard kind or component.
  Leave it until something needs one.
