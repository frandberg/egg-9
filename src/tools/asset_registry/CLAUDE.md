# src/tools/asset_registry/

The pipeline's build-time executable. Everything that touches `registry.json`, plus the two
generators that need an asset's uuid. The root `CLAUDE.md` holds the `asset-reg` command
and the `mr_glsl` rationale this file cites; `src/assets/CLAUDE.md` holds the formats it reads and
writes; `build/CLAUDE.md` holds the build steps that run it.

- **Named for the registry**: it edits the registry and generates what is read from it. Turning
  sources into artifacts of another shape is `asset_baker`'s. Its ops module is `registry_ops`; the
  command is a project's `asset-reg` step.
- `add`, `set`, `remove` and `list` **are** meant to be typed, through `egg9 build . asset-reg -- …`
  in a project.
  `manifest` and `names` are not — each is driven by a cached `Run` in `build/assets/assets.zig`.
- **Files by concern**: `main.zig` parses the command line and dispatches, `args.zig` derives `add`'s
  flags, `command_line.zig` is the command line's failure and its registry lookup, `ops.zig` is the
  one write path, and `names.zig` generates `asset_names.zig`.
- **`names` writes each atlas's animations beside its sprites**: `<atlas>_animations`, an index per
  frame tag, as `<atlas>_sprites` has one per frame, so code plays an animation by a name the build
  checks. Written for every atlas, empty for one with no tags, so naming the namespace never depends on
  the art. `renderAtlasAnimations` is pure over a parsed layout, and its output is pinned by a test.
- **`names` also writes each scene's entities** (`<scene>_entities`, an `asset.EntityUuid` per tag),
  from `--scene`/`--scene-source` pairs the build passes as `--atlas`/`--atlas-source` are. It reads a scene
  through `asset.scene.readEntityTags` — the envelope, the uuids and the tags, never the components,
  which are the engine's (`engine.scene2d`) — refuses an entity without a tag, and refuses every tag two entities
  share (`asset.scene.findTagConflicts`) with every entity's uuid, writing nothing for that scene.
  `renderEntityNames` returns the conflicts rather than failing the process, so its tests can see
  them; both its output and the refusal are pinned by tests.
- **And each scene's collections** (`<scene>_collections`, `renderCollections`), from
  `--collections`/`--collections-source` pairs the build passes for a scene whose registry entry names
  a collections file (`asset.Collections`): an `[_]asset.EntityUuid` per collection in its authored
  order, each member's tag in the doc comment above it, so code loops over a collection and still
  names each member by its own constant. The step fails, naming the scene, the collection and the
  entity, on a name that is no identifier or is taken, an entity that is no uuid or is listed twice
  (`Collections.findProblem`), and an entity the scene's tags do not have — a scene's own entities
  only, never an instance's or an override entry. Output and refusals are pinned by tests.
- **And each animator's parameters** (`<animator>_parameters`, `renderParameters`), from
  `--animator`/`--animator-source` pairs: an `asset.BoolParameter`, `FloatParameter` or `Trigger` per
  parameter, each the animator's handle and the parameter's index, read through
  `asset.animator.readParameters` — the envelope and the parameters, never the states or the
  transitions, which are `engine.animation`'s. A name two parameters share fails the step. Output
  and refusal pinned by a test.
- **And each rig's parts and each rig clip's events** (`<rig>_bones`, `<rig>_slots`,
  `<rig>_attachments`, `<rig>_constraints`, `<rig>_masks`, `renderRigParts`; `<clip>_events`,
  `renderRigEvents`), from `--rig`/`--rig-source` and `--rig-clip`/`--rig-clip-source` pairs: an
  `asset.RigBone`, `RigSlot`, `RigAttachment`, `RigConstraint` or `RigMask` per part, the rig's handle and its index in the file, and an
  `asset.RigEvent` per event name, each once in the order it first appears. **A clip is checked
  against its rig here**, since this is where the registry's uuids are and the build has none
  (`build/CLAUDE.md`): the rig its file names found by uuid (`findClipRig`), and
  `RigClip.checkAgainst` run on the two — a clip naming no registered asset, an asset of another
  kind, a bone, slot, attachment, constraint or group its rig lacks, a slot under a group not holding
  it, a constraint keyed with a value of the other kind, or a group's effect keyed where it has none
  fails the step, naming the clip, the rig and the name (`ClipMismatch`). Output pinned by tests, the
  rig's lookup, and the sentence for every kind of mismatch.
- **And each prefab's named entities** (`<prefab>_entities`, `renderEntityNames`), from
  `--prefab`/`--prefab-source` pairs, so renaming one breaks the build as retagging an entity of a
  scene does. **Typed apart from a scene's
  `asset.EntityUuid`**, because no scene holds an entity under a prefab entity's uuid: looking one up
  in a scene directly is a compile error, not a miss. **Carrying the prefab**, so a lookup through an
  instance of another prefab is refused (`error.InstanceOfAnotherPrefab`) rather than finding
  nothing. One namespace per prefab, not one per instance's entity, which would repeat the prefab's
  names in every scene that places it.
- **`set` exists so correcting a field does not re-mint the uuid.** The alternative is `remove`
  then `add`, which gives the same asset a new identity and churns every constant in the generated
  `asset_names.zig` for a one-field fix. `ops.set` is find, overwrite, write, through `Registry.find`'s
  `?*Entry`; `main.zig` makes the patch against the entry `ops.find` returns.
  - **A field whose flag is absent keeps its current value**, rather than reverting to the struct
    default — `args.makeMetaDataPatch` versus `makeMetaData`, which differ only in whether they start
    from the existing metadata or from defaults. Rebuilding from defaults would make
    `set --name=post --stage=fragment` silently reset `entry_point` to `"main"`, which is the
    exact trap the `add` echo exists to surface. Both are one `metaDataWith` with an optional `current`,
    so the two cannot drift.
  - `--source-path` moves an asset that has moved on disk, keeping its identity. Validated through
    the same `ops.requireSource` as `add`, so the anchor rule holds.
- **`--registry` is optional on every subcommand**, falling back to the nearest `registry.json` at
  or above the working directory (`command_line.resolveRegistryPath`). The build step always passes
  it, so this matters only for the installed binary — but it is what makes that binary self-sufficient
  rather than failing on a missing flag, and running it from inside the asset tree is the one way
  to get shell completion on the anchor-relative paths it stores. Upward rather than a downward
  scan: it cannot pick the wrong registry when a project has several.
- **`ops.zig` is the one write path**, exposed as the `registry_ops` module. Everything that reads or
  writes `registry.json`, validates a source path or formats an entry lives there, so `main.zig` is
  argument parsing and nothing else. It holds no stdout and no state of its own: the editor links it,
  so the command line hands `echoEntry` the writer it prints to. **The editor writes through it
  too** — a scene made new, a selection saved as a prefab — through a second instance built for the
  app's target (the published `registry_ops` module; `build/CLAUDE.md` on mismatched targets).
  - **An operation fails with an error and a sentence, never by ending the process.** Each returns
    what is wrong as an error (`error.AssetNameTaken`, `error.AssetNotFound`,
    `error.AssetSourceMissing`) and writes what a person needs into the context's `Problem`; the
    command line prints it and exits, and the editor shows it in its status line. Not `fail`, which
    exits — right for a build tool, and it would close an editor over a typo. `fail` is the command
    line's own (`command_line.zig`), for its parsing and `resolveRegistryPath`. A test on a temporary
    registry pins that a failed operation leaves the file as it was.
  - **Writes are atomic**: beside the file, synced, renamed over it. A registry half written by a
    crash or a full disk would be the one file every build reads.
  - `ops.add` takes an already-built `asset.MetaData` union, so it is not generic over `Kind` and the
    per-kind `inline for` stays in the collecting code.
  - A **module** rather than a plain sibling file: it gets its **own test step** in `build.zig`. A
    module's tests are not collected by a root that merely imports it, so `asset_registry`'s step does
    not reach them — easy to miss, because the test binary builds and passes either way.
  - Not an interactive prompt as a second front end: its prompt loop would be a second `inline for`
    over `MetaData`'s fields with its own per-type switch, paralleling `args.zig:parseValue`, so a
    metadata field of a new type would mean editing two reflective surfaces — and `add` is only two
    flags anyway.
- **`add`'s flags are generated from the formats, not written out** (`args.zig`): one per `Kind`
  tag naming a source path, spelled as a field's flag is (`collision_mesh` is `--collision-mesh`), and
  one per metadata field across every kind. A field with a default is optional; one without is **required**, which is what makes `--stage` required for a shader
  with no per-kind code anywhere. This keeps "adding a metadata field needs no code" true of the
  CLI as well as of the file format, and an unsupported field *type* is a `@compileError` rather
  than a silent omission.
  - Metadata flags are shared between kinds, not namespaced: a field name means the same thing
    wherever it appears — `--color-space` is the same question for a texture and for an atlas. A flag
    belonging to another kind is rejected by `metaDataWith`, so `--stage=vertex` on a texture is not
    silently accepted.
  - Conversion is ours rather than `clap.parsers.enumeration`: using clap's would mean generating
    a `value_parsers` struct with per-field placeholder names via `@Type`, and it reports a bare
    `NameNotPartOfEnum` without saying which flag was wrong. Parsing every value as `<str>` and
    converting afterwards keeps the generated usage trivial and lets the error name the flag and
    list the valid tags.
  - Two mechanical traps. `clap.parsers.string` yields `[]const u8`, dropping the sentinel
    `shader.MetaData.entry_point: [:0]const u8` needs, so that case must `dupeSentinel`. And the field-name →
    flag-name helper has to stash its array in a container-level const; returning `&out` from a
    comptime block is *"function called at runtime cannot return value at comptime"*.
- **`ops.echoEntry` and `args.parseValue` must accept the same field types.** `echoEntry` formats
  what `parseValue` parses, so a type accepted by one and not the other is a build break the day a
  metadata field of that type appears (*"invalid format string 's' for type 'bool'"*). Both
  `@compileError` on an unknown type rather than one silently diverging from the other. They accept
  enums, bools, integers, floats, strings and optionals — the child's value, or `none`, which unsets
  one under `set` and is what `add` echoes for an unset field.
- **stdout is written with `writerStreaming`, never `writer`.** `std.Io.File.writer` initializes
  in *positional* mode — the returned value carries `pos = 0` and writes via
  `fileWritePositional` — so every freshly created writer starts at byte offset 0 of the target.
  Against a terminal that is invisible; with stdout redirected it is data loss:
  `asset-reg -- list > out.txt` would hold only the last line printed, over the stale tail of a
  longer earlier one. Streaming appends at the shared file offset, which is the only correct mode
  for a stdio stream. Every tool's stdout and stderr is streaming. `main.zig` makes one writer for a
  command's output and flushes it once the command succeeds, rather than per line.
- **`add` prints the whole entry it wrote**, every metadata field included. The point is the
  defaults: `color_space` defaults to `.linear`, which is right for data and wrong for color art,
  and color shipped as linear goes unnoticed easily (`src/runtime/CLAUDE.md`, the color-space
  trap). Echoing what was written is what makes an unintended default visible, and it needs no
  per-field special case. Not `--color-space` required for the color kinds, which would put one
  exception into an otherwise fully reflective flag rule.
- A **default asset name** is derived from the source path when `--name` is omitted
  (`format/spec.zig:makeDefaultName`): for a shader the basename with dots replaced, because
  `triangle.vert` and `triangle.frag` differ only by extension; for anything else the basename
  minus its extension. `--name` gives any other.
- **`zig-clap` does the tokenizing**, as a host-tool dependency only — nothing at runtime uses it.
- **Why an executable and not a custom `Step`.** A custom step cannot import `asset` either —
  build.zig's own compilation resolves nothing but `std` — so it would mean manipulating
  `registry.json` and `manifest.json` at the `std.json.Value` level: the schema as string literals
  in build code, a second writer of the manifest format beside the reflective one in
  `Manifest.zig`, and a hand-rolled `std.Build.Cache.Manifest` to recover the caching `Run` gives
  away. Roughly 150 lines restating what `Registry.zig`/`Manifest.zig` already define as types and
  pin with a byte-for-byte round-trip test — and a rename on either side would break silently,
  with no compile error and no test watching. This is the same reasoning that keeps `mr_glsl` a
  separate binary.
- **The registry is a file edited through this tool, not assets declared in Zig in a `build.zig`**:
  the editor registers what it makes, which needs data both it and the command line write through
  one path.
- **Its `asset`, `utils` and `clap` are private instances for its own target** (`createToolModules` in
  `build/internal/modules.zig`): handing a tool the app-targeted `asset` miscompiles quietly on a
  cross-compile (`build/CLAUDE.md`, known hazards).
- Installed beside the editor, as every build tool is, which passes it to a project's build
  (`build/CLAUDE.md`).
