# Design: a scene format the engine closes

**Status:** implemented 2026-10-18 (commits `ad22e2f`, `9d8ffed`). It was a sketch first (`607bd2e`),
whose central proposal, a `Kind` component, was rejected; the decided design is below, and the
rejected one is recorded at the end. The rationale lives beside the code:
- `src/engine/CLAUDE.md`, under `scene/` and `entities/` (which `authoring/` became);
- `src/assets/CLAUDE.md`, for the envelope and `EntityUuid`;
- `src/tools/asset_tool/CLAUDE.md` and `build/CLAUDE.md`, for the generated names;
- `editor/CLAUDE.md`, for tags;
- `sandbox/CLAUDE.md`, for roles by tag and by prefab.

**Since:** the `name` component is spelled `tag` (`entities.Tag`), its rule is
`findTagConflicts` — every shared tag, as values — with an empty tag refused where a file is read
(`error.EmptyTag`), and the envelope is checked once (`asset.scene.checkEnvelope`). Prefabs came after
this design, and the sandbox's coins are found as instances rather than by name. The names below are
the ones of the time.

## Why

An authored entity was a uuid plus components from a set **the game declared**
(`pub const Components` on the game, `scene.Scene(Components)`). The set held the engine's standard
components beside the game's own: `Role` and `Spin` in the sandbox. That was decided on 2026-10-12, so
the editor could know the engine's components by type and edit the rest by reflection.

What it cost:

- **The format was the engine's, but the vocabulary was each game's.** No tool could read a scene
  without the game's code, so there was one editor binary per game. "Scene schema export" was on the
  list only to paper over that.
- **The game carried an editor contract.** `Components` sat on the app type because the editor
  found it there. The editor then found the engine's components among the game's by type
  (`componentOfType`), with compile errors for a game missing a transform or a sprite.
- **A scene file meant nothing on its own.** `"role": "coin"` was readable only by the game that
  declared `Role`.

## The model, as decided with the user

It works like an ECS. A scene holds the engine's components only, and the game decides what to do
with them.

- A coin is a transform, a sprite (which holds the texture asset needed to draw it) and a body.
- All the logic is in game code.
- The game addresses entities by uuid, as it addresses assets, through named constants the build
  generates.

## The shape, as built

- **`engine.scene`** is the closed set: `Components` (`name`, `transform`, `sprite`, `body`,
  `tilemap`, `tilemap_collider`) and `Scene = entities.Store(Components)`.
  - It is its own directory above the systems, because it names each system's components and
    `scene/` sits below the renderer that imports it.
  - The storage stays generic, renamed `entities.Store(Components)` when the closed set took the name
    `engine.scene` (it was `engine.authoring` first). Its serializer rules are tested
    on component sets of their own.
- **`Name` is the entity's tag.** It is unique within its scene, never empty, and optional.
  - The build generates `asset_names.<scene>_entities.<name>: asset.EntityUuid`, mirroring an atlas's
    `<atlas>_sprites`.
  - Renaming an entity breaks the build of whatever named it.
  - A duplicate fails the build and names both uuids.
- **What the generator needed moved into `asset`.**
  - `EntityUuid`, beside the asset handles.
  - The scene envelope (`format_name`, `format_version`), with `entityNames`, which reads the envelope,
    the uuids and the names, and nothing else.
  - `nameProblem`, the one statement of the naming rule, applied by the generator to a file and by
    `engine.scene.nameProblem` to a scene in memory.
  - The components stay `engine.scene`'s to read.
- **The sandbox decides meaning by name.** `Role` is a live-only type in its game. The player, the five
  coins and the saw are named constants, and the saw's spin speed is a constant in game code.
- **The editor names what it adds.** A drop takes the asset's name, and a paste or a duplicate takes
  its original's, each numbered past what is taken (`document/naming.zig`).
  - The inspector never carries a name across a selection, and flags a taken one.
  - Saving refuses a scene with two entities named alike.
  - `components.zig` and its per-game check went.
- **No format version bump.** The envelope is unchanged, and a component the set does not have is
  ignored by the existing rule.

## Consequence, accepted

**A coin placed in the editor is a coin only once game code lists its name.** The scene says what is
there; the game says what it means. Data that differs per entity, like a spin speed, is game code
keyed by name.

**Answered by prefabs (2026-10-18):** a kind of entity the game knows without listing each instance
is a prefab's instances. A prefab is an asset holding one entity's components; an instance names it,
and the engine resolves it at load, so the game finds every coin by its prefab and no game data enters
the scene format. See `src/engine/CLAUDE.md`, `scene/`.

## Rejected: a `Kind` component with typed fields

The sketch proposed:
- one engine-defined `Kind` component carrying a kind name and typed field values;
- kinds declared in a project file, LDtk style;
- a generated typed union for the game.

The user rejected it. The game's data would still be in the scene, under a schema of its own, which
was the vocabulary problem one level down. Entities should instead have many general components, and
the game should define what to do with them.
