# src/tools/asset_registry/

The pipeline's build-time executable. Everything that touches `registry.json`, plus the two
generators that need an asset's uuid. The root `CLAUDE.md` holds the `zig build asset-reg` command
and the `mr_glsl` rationale this file cites; `src/assets/CLAUDE.md` holds the formats it reads and
writes.

- **Named for the registry — a rename.** It was `asset_tool`, the one tool that concerned assets.
  Baking fonts is a second (`asset_baker`, turning sources into artifacts), and "the asset tool"
  stopped saying which; this one edits the registry and generates what is read from it. Its ops
  module was `asset_ops` and is `registry_ops`. `zig build asset-reg` kept its name.
- `add`, `set`, `remove` and `list` **are** meant to be typed, through `zig build asset-reg -- …`.
  `manifest` and `names` are not — each is driven by a cached `Run` in `build/assets/assets.zig`.
- **Files by concern**: `main.zig` parses the command line and dispatches, `args.zig` derives `add`'s
  flags, `ops.zig` is the one write path, and `names.zig` generates `asset_names.zig`. The generator
  sat at the bottom of `main.zig` while this file and `ops.zig` said `main.zig` was argument parsing
  and nothing else (root `CLAUDE.md`, Structure); moved, its output byte-identical.
- **`names` writes each atlas's animations beside its sprites**: `<atlas>_animations`, an index per
  frame tag, as `<atlas>_sprites` has one per frame, so code plays an animation by a name the build
  checks. Written for every atlas, empty for one with no tags, so naming the namespace never depends on
  the art. `renderAtlasAnimations` is pure over a parsed layout, and its output is pinned by a test.
- **`names` also writes each scene's entities** (`<scene>_entities`, an `asset.EntityUuid` per tag),
  from `--scene`/`--scene-source` pairs the build passes as `--atlas`/`--layout` are. It reads a scene
  through `asset.scene.readEntityTags` — the envelope, the uuids and the tags, never the components,
  which are `engine.scene`'s — refuses an entity without a tag, and refuses every tag two entities
  share (`asset.scene.findTagConflicts`) with every entity's uuid, writing nothing for that scene.
  `renderSceneEntities` returns the conflicts rather than failing the process, so its tests can see
  them; the output is pinned, and the duplicate test fails with the check removed.
- **`set` exists so correcting a field does not re-mint the uuid.** The alternative is `remove`
  then `add`, which gives the same asset a new identity and churns every constant in the generated
  `asset_names.zig` for a one-field fix. `Registry.find` already returns `?*Entry`, so the whole
  command is find, overwrite, write.
  - **A field whose flag is absent keeps its current value**, rather than reverting to the struct
    default — `args.metaDataPatch` versus `metaDataFor`, which differ only in whether they start
    from the existing metadata or from defaults. Rebuilding from defaults would make
    `set --name=post --stage=fragment` silently reset `entry_point` to `"main"`, which is the
    exact trap the `add` echo exists to surface. Both are one `metaDataWith` with an optional `current`,
    so the two cannot drift.
  - `--source-path` moves an asset that has moved on disk, keeping its identity. Validated through
    the same `ops.requireSource` as `add`, so the anchor rule holds.
- **`--registry` is optional on every subcommand**, falling back to the nearest `registry.json` at
  or above the working directory (`ops.resolveRegistryPath`). The build step always passes it, so
  this matters only for the installed binary — but it is what makes that binary self-sufficient
  rather than failing on a missing flag, and running it from inside the asset tree is the one way
  to get shell completion on the anchor-relative paths it stores. Upward rather than a downward
  scan: it cannot pick the wrong registry when a project has several.
- **`ops.zig` is the one write path**, exposed as the `registry_ops` module. Everything that reads or
  writes `registry.json`, validates a source path or prints an entry lives there, so `main.zig` is
  argument parsing and nothing else. **The editor writes through it too** — a scene made new, a
  selection saved as a prefab — through a second instance built for the app's target
  (`Modules.registry`; `build/CLAUDE.md` on mismatched targets).
  - **An operation fails with an error and a sentence, never by ending the process — a reversal.**
    Each returns what is wrong as an error (`error.DuplicateAssetName`, `error.UnknownAsset`,
    `error.AssetSourceMissing`) and writes what a person needs into the context's `Problem`; the
    command line prints it and exits, as it did, and the editor shows it in its status line. They
    called `fail`, which exits — right for a build tool, and it would have closed an editor over a
    typo. `fail` remains the command line's own, for its parsing and `resolveRegistryPath`. Tested on
    a temporary registry: a remove of a name it lacks and an add of a missing source each fail with
    their error and sentence and leave the file as it was; inverted.
  - **Writes are atomic**: beside the file, synced, renamed over it. A registry half written by a
    crash or a full disk would be the one file every build reads. `ops.add` takes an already-built `asset.MetaData` union, so
  it is not generic over `Kind` and the per-kind `inline for` stays in the collecting code.
  - A **module** rather than a plain sibling file, and the reason survives having one front end:
    it gets its **own test step** in `build.zig`. A module's tests are not collected by a root
    that merely imports it, so `asset_registry`'s step does not reach them — easy to miss, because the
    test binary builds and passes either way.
  - It briefly had a second consumer, an interactive `asset_prompt` binary. That was deleted: its
    prompt loop carried a second `inline for` over `MetaData`'s fields with its own per-type
    switch, paralleling `args.zig:parseValue`, so a metadata field of a new type meant editing two
    reflective surfaces. Two shapes over one struct is the thing this module layout exists to
    avoid, and `add` is only two flags anyway.
- **`add`'s flags are generated from the formats, not written out** (`args.zig`): one per `Kind`
  tag naming a source path, and one per metadata field across every kind. A field with a default
  is optional; one without is **required**, which is what makes `--stage` required for a shader
  with no per-kind code anywhere. This keeps "adding a metadata field needs no code" true of the
  CLI as well as of the file format, and an unsupported field *type* is a `@compileError` rather
  than a silent omission.
  - Conversion is ours rather than `clap.parsers.enumeration`: using clap's would mean generating
    a `value_parsers` struct with per-field placeholder names via `@Type`, and it reports a bare
    `NameNotPartOfEnum` without saying which flag was wrong. Parsing every value as `<str>` and
    converting afterwards keeps the generated usage trivial and lets the error name the flag and
    list the valid tags.
  - Two mechanical traps, both found the hard way. `clap.parsers.string` yields `[]const u8`,
    dropping the sentinel `shader.MetaData.entry_point: [:0]const u8` needs, so that case must
    `dupeZ`. And the field-name → flag-name helper has to stash its array in a container-level
    const; returning `&out` from a comptime block is *"function called at runtime cannot return
    value at comptime"*.
- **`ops.echoEntry` and `args.parseValue` must accept the same field types.** `parseValue` took
  `bool` and `int` while `echoEntry` formatted everything non-enum with `{s}`, so the
  `generate_mipmaps: bool` that `format/texture.zig` anticipates was a build break waiting to
  happen — confirmed by uncommenting it and getting
  *"invalid format string 's' for type 'bool'"*. Both now `@compileError` on an unknown type
  rather than one silently diverging from the other. Floats joined both together, with
  `pixels_per_unit`; optionals, with an atlas's `normal_map` — the child's value, or `none`, which
  unsets one under `set` and is what `add` echoes for an unset field.
- **stdout is written with `writerStreaming`, never `writer`.** `std.Io.File.writer` initialises
  in *positional* mode — the returned value carries `pos = 0` and writes via
  `fileWritePositional` — so every freshly created writer starts at byte offset 0 of the target.
  Against a terminal that is invisible; with stdout redirected it is data loss, and it was real:
  `asset-reg -- list > out.txt` wrote only the last line it printed, over the stale tail of a
  longer earlier one. Streaming appends at the shared file offset, which is the only correct mode
  for a stdio stream. `echoEntry` and `listAssets` additionally take one writer and flush once
  rather than per line.
- **`add` prints the whole entry it wrote**, every metadata field included. The point is the
  defaults: `color_space` defaults to `.linear`, which is right for data and wrong for colour art,
  and shipping colour as linear is a mistake that already went unnoticed here for a long time (see
  `src/runtime/CLAUDE.md`). Echoing what was written is what makes an unintended default visible, and
  it needs no per-field special case. The alternative — requiring `--color-space` for the colour
  kinds — would have put one exception into an otherwise fully reflective flag rule.
- A **default asset name** is derived from the source path when `--name` is omitted
  (`format/spec.zig:nameFromSourcePath`): for a shader the basename with dots replaced, because
  `triangle.vert` and `triangle.frag` differ only by extension; for anything else the basename
  minus its extension. It reproduced five of the first six names the platformer registry held (they are
  `tests/assets/`' fixtures now), and the sixth (`test_alpha_texture`) is why `--name` exists.
- **`zig-clap` does the tokenizing**, as a host-tool dependency only — nothing at runtime uses it.
  It needs its own host-targeted module instance for the same reason `asset` and `utils` do, below.
- **Why an executable and not a custom `Step`.** A custom step cannot import `asset` either —
  build.zig's own compilation resolves nothing but `std` — so it would mean manipulating
  `registry.json` and `manifest.json` at the `std.json.Value` level: the schema as string literals
  in build code, a second writer of the manifest format beside the reflective one in
  `Manifest.zig`, and a hand-rolled `std.Build.Cache.Manifest` to recover the caching `Run` gives
  away. Roughly 150 lines restating what `Registry.zig`/`Manifest.zig` already define as types and
  pin with a byte-for-byte round-trip test — and a rename on either side would break silently,
  with no compile error and no test watching. This is the same reasoning that keeps `mr_glsl` a
  separate binary.
- **Its `asset` and `utils` are private host-targeted instances**, built beside it with
  `b.createModule` — never a second `b.addModule("asset", …)`, which would overwrite the public
  entry a downstream consumer resolves. A `Module` carries its own `resolved_target` and emits a
  per-module `-target`, and **nothing checks that an imported module's target matches the
  compilation's root**: handing this host tool the app-targeted `asset` module does not fail, it
  miscompiles quietly (LLVM "not a recognized processor/feature" warnings, wrong codegen). It only
  bites on a real cross-compile, because a native `standardTargetOptions` query emits nothing.
  - Untargeted modules would inherit correctly from whichever root imports them, which is the
    tidier fix and does not work here: `addTest` panics on a root module without a known target,
    and `asset`/`utils` both have test steps. So the public pair keeps `.target` and the tool gets
    its own. The duplicate compilation is the price.
- Installed, for the same reason `mr_glsl` is: `Dependency.artifact` only searches install steps,
  so an artifact that is never installed is invisible downstream. That is what makes
  `assets.Tools.get(dep)` able to hand a consumer both tools.

