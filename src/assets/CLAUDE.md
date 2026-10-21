# src/assets/

Module `asset` — the asset vocabulary and both file formats, in two layers split by whether a thing
needs an asset's *identity*. The root `CLAUDE.md` holds the build commands and the project-wide
design principles; `build/CLAUDE.md` holds the build graph that consumes these formats, and
`src/tools/asset_registry/CLAUDE.md` the executable that writes the registry.

- **`src/assets/format/` is pure `std` and no file in it may ever gain a named import.** That is
  load-bearing, not stylistic — `build/assets/assets.zig` and `build/internal/shaders.zig`
  `@import` these files by relative path, and build.zig's own compilation can resolve nothing but
  `std`: a named module cannot be injected into it, because modules only exist once `build()`
  runs. The invariant is what lets the build graph *share* `Kind`, `MetaData`, `AssetSpec` and the
  artifact-path scheme instead of re-implementing them. Check with
  `grep -rn 'const .* = @import' src/assets/format/ | grep -v '"std"' | grep -v '\.zig")'` — it
  must report nothing (the older pattern matched comments; see `format/format.zig`).
  Formats only: *producing* artifacts is not here — see `build/assets/assets.zig`.
- **Everything above `format/` — the handles, `Registry`, `Manifest` — imports `utils` (for `Uuid`),
  so the build graph cannot see it at all.** It reaches those through `asset_registry` instead; see
  `src/tools/asset_registry/CLAUDE.md`. The directory split is what makes the purity rule checkable
  with one grep rather than being a claim about a file list.
- **`Uuid(tag)` lives in `utils`, not here** — reversed from the original placement, and worth the
  note because the old rationale ("`asset` is its only consumer, and `utils` is a named module")
  reads convincingly. The first half stopped being true once serialized entities needed the same
  generic; reaching it as `@import("asset").Uuid` would have been backwards layering. The second
  half is a real obstacle, not an argument: gaining `@import("utils")` is exactly what put
  `Registry`/`Manifest` out of the build's reach, and `asset_registry` is the answer to it. The
  alternative considered was relative-importing `src/utils/uuid.zig` from build scripts, which
  works — but only by moving the "must never gain a named import" constraint onto that file
  forever, where nobody would expect it.
- `Kind` (texture/shader/atlas/scene/tilemap/prefab/font); `Uuid` (a kind-less asset id, what the file format stores)
  and the kind-typed `Handle`/`TextureHandle`/`ShaderHandle`/`AtlasHandle`/`SceneHandle`/`TilemapHandle`/`PrefabHandle`/`FontHandle`
  built from it (`Handle.fromUuid`), which exist for type safety at *use* sites rather than in the file format;
  per-kind `MetaData` (`shader.zig`: stage and entry point; `texture.zig` and `AtlasLayout.zig`: colour
  space, pixels per unit, filter and mipmaps; `font.zig`: bake size, distance range and charset;
  `scene.zig`, `Tilemap.zig` and `prefab.zig`: nothing) — plain data only; the compiler and the
  baker are external, invoked by the build.
- **A prefab is a scene file holding exactly one entity**, registered as a kind of its own
  (`asset-reg -- add --prefab=prefabs/coin.json`), copied as authored to `prefabs/`, and read as bytes
  (`Assets.loadPrefab`/`prefabBytes`). The format is the scene's, so there is nothing here to parse or
  check, and nothing new for the serializer, the clipboard or an inspector to learn; `engine.scene`
  reads it, and refuses a file of more or fewer than one entity. Its uuid identifies the definition
  only. The loader reads both kinds through one function (`readSceneFile`). A kind of its own rather
  than a scene with a flag, so an entity can name it by a typed handle (`PrefabHandle`) and the
  registry lists prefabs apart from levels.
- **A scene is an asset copied as authored, and its metadata is empty on purpose.** Its components
  belong to `engine.scene`, which reads them; the asset pipeline registers, copies and names the
  file, and an app reads it as bytes through `Assets.loadScene`/`sceneBytes`.
  - **The envelope and the entities' tags are here (`format/scene.zig`); the components are not.**
    `format_name` and `format_version` live here, so the one definition is one the build can see too,
    and `checkEnvelope` is the one check of them — the build's reader and `engine.entities`' load both
    call it, and agree on a version kept as text. They disagreed once, over a non-integer version.
    `readEntityTags` reads the envelope and each entity's uuid and `tag` — nothing else — for the
    build to generate a constant per entity, refusing an empty tag (`error.EmptyTag`) and an entity
    with none (`error.UntaggedEntity`): every entity of a scene has a tag, since it is what code and an
    editor know the entity by. A prefab's entity has none, and is never read here. `findTagConflicts` is the one statement of the rule that a tag is
    one entity's, returning every shared tag with every entity using it — values, not an error, which
    carries no payload — and `engine.scene` applies it to a scene in memory. The key `tag_component` is
    checked against the engine's component at compile time.
  - **The build does not check a scene's components.** `format/` is pure `std` and cannot import
    `engine.scene`, and restating the check here would be a second definition of the format. A
    malformed component fails at `Scene.parse`, whose `Diagnostics` names the field and entity — a
    better error than the build could give.
  - **`EntityUuid` is here too** (`handle.zig`, beside the asset handles): an authored entity's
    identity is the scene format's vocabulary, as an asset's `Uuid` is the registry's, and the
    generated entity names import only this module. It was `engine.scene.EntityUuid`.
  - **Empty rather than speculative**, because the two directions are not symmetric: adding a field
    later costs nothing, removing one breaks every registry that carries it (see `Registry.parse`
    below). `{"scene": {}}` is what an entry looks like, pinned by the registry round-trip test.
- **Textures and atlases say what scale their art is drawn at: `pixels_per_unit`** (default 100),
  a property of the art like its colour space — so every program sizes it alike rather than each
  declaring a `world_per_pixel` and agreeing by hand. `Registry.parse` and `Registry.write` refuse a
  scale that is not positive and finite (`validatePixelsPerUnit`), so the tool cannot write a registry
  the next build would choke on. Its test fails with the check removed.
- **They say how they are sampled too: `filter`** (`linear` or `nearest`, default `linear`). Pixel
  art is drawn `nearest` and a painting `linear`, and that is the art's, not the app's: it was a
  setting on the renderer, so one app could not mix the two, and a second program drawing the app's
  art had to be told it. Loaded, it is `Gpu.Sampler.Filter` on `core.Assets.Atlas` and `core.Assets.Texture`.
- **And whether they are mipped: `mipmaps`** (default `true`), for the same reason — anything a camera
  can zoom out from wants mipmaps, an image only ever shown at its own size does not, and which it is
  is the art's. It replaced the long-commented `generate_mipmaps`. The levels are made at load
  (`src/runtime/CLAUDE.md`); an atlas page gets only as many as its padding allows. Adding it rewrote
  every registry entry once with its default.
- **A tilemap is a grid of atlas sprites in a format of its own** (`format/Tilemap.zig`):
  `{"format":"egg9.tilemap","version":1,"atlas":"<uuid>","width","height","palette","cells"}`, cells
  row-major and top row first, `0` empty and `n` naming `palette[n-1]`, each palette entry a sprite
  *name*, whether it is solid, whether it is one-way, and its collider's `inset` from the cell's edges
  in cells, and `cell_size`, a cell's side in world units (default 1). It is what the renderer's
  `Tilemap` and physics' `TilemapCollider` components point at.
  - **`cell_size` is the map's, in its file** — a move from the component, when one component held
    both systems' data and the split left two needing it (`src/engine/CLAUDE.md`, tilemaps). Below
    both, in what they share; in the file rather than the registry because the format is ours, where
    an atlas's `pixels_per_unit` is registry metadata because an artist's PNG cannot carry it. Written
    always, validated positive and finite (`TilemapCellSizeInvalid`), read as 1 from an older file.
  - **`one_way` and `inset` arrived so a row of platforms could be one tilemap entity.** A plank's
    collider is the top three eighths of its cell and lets bodies jump up through it; whole-cell solid
    tiles could not say either, which is why the platformer's planks used to be seven entities. Both are
    per palette entry, like `solid`, and both mean nothing without it — a non-solid entry setting them
    is `TilemapCollisionWithoutSolid`, not silently ignored. Insets must be finite, non-negative and
    leave something of the cell (`TilemapInsetInvalid`). An older file reads them as defaults.
  - **`write` emits every palette field, defaults included**, as `Scene.save` writes every component
    field: the file says everything about a tile, and a field's place on its line never moves. Adding
    the fields therefore migrated `ground.json` once.
  - **Unlike a scene, the build checks it**: the format is pure `std`, so `addArtifacts` parses each
    tilemap at configure time and a malformed one fails `zig build` with the format's own error name.
    The runtime parses it too and hands back the parsed map. What neither checks is that the palette's
    sprite names exist in the atlas — that needs the atlas's layout, and is reported (once per name)
    when the tilemap is drawn.
  - **The atlas is named inside the file, not in the registry metadata**, which stays empty like a
    scene's. Against the reference rule below this is the "genuinely share a third" case — one
    tileset, many maps — but the reference belongs with the cells because the file is what an
    editor's tile brush writes, cells and tileset together, and a metadata field would be a second
    place to keep in step with it. The cost is the one stated below: nothing validates the uuid
    resolves to an atlas until the tilemap is drawn. The format checks that it is a version-4 uuid
    — everything `Uuid.parse` checks, restated because `format/` is pure `std` — so a map that loads
    parses its atlas at every use without failing. It checked the hex alone once, which left a
    version-1 uuid to fail each time the map was drawn.
  - **Names, not atlas indices, in the palette**, by `SpriteRef`'s rule: a name survives a re-export
    in another order.
  - **`write` puts one grid row per line**, so painting a tile is a one-line diff, and parse-then-write
    is byte-identical (tested).
  - **`clone` copies a map into an allocator of the caller's**, strings and cells included — how a
    loaded map, which is immutable, is taken to be changed. Its test frees the
    source before writing the copy; a clone sharing the cells or the names reads freed memory.
- **A font is a TrueType face baked at build time into a distance-field page and its glyphs'
  metrics** (`asset-reg -- add --font=fonts/Inter-Regular.ttf`). The registry says how to bake it
  (`font.zig`: `bake_size` pixels per em, `distance_range` pixels, `charset` — `ascii` or `latin1`,
  named sets so the flags stay reflective); `asset_baker` does it (`src/tools/asset_baker/CLAUDE.md`);
  what comes out is `FontLayout.zig`'s format.
  - **`FontLayout.zig` is the baked font**: `{"format":"egg9.font","version":1,"page", "page_size",
    "bake_size","distance_range","line_height","ascent","descent","glyphs","kerning"}` — each glyph
    its codepoint, advance and, if it draws, its `ink`: a `plane` (its quad's box from the pen) and a
    `rect` in the page. **Metrics in em units, y up**, so a text's size is one number whatever it was
    baked at; page positions in pixels, top-left, as an atlas's. Glyphs and kerning pairs are sorted
    and validated so (`find`, `findKerning` are binary searches). The baker writes it through `write`
    and the loader parses it: one owner of the format, round-trip tested.
  - **A font owns its page, as an atlas does** — the reason the reference rule below gave in advance.
    The page is named inside the layout and sits beside it; one registry entry installs both.
  - **`pages.zig` is what every packed page shares**, an atlas's and a font's: the region and size
    types, `isBeside` (a page named relative to its layout does not escape it), `measureGap` and
    the mip rule — as deep as half the smallest gap between regions. It was the atlas's alone; a
    font's page asked the same questions, so they moved down a level rather than being written twice.
    A font's gap counts its glyphs' padding (`FontLayout.countMipLevels`): a glyph's padding holds its
    own distances, fading to nothing where its rect ends.
  - **The artifact is not the source**: `fonts/<stem>.json` and `fonts/<stem>.png`
    (`artifact_path.zig`, `fontPageName`), where every other kind keeps its source's name.
- `Registry.zig` — `Registry`/`Registry.Entry`, the one definition of what a registry entry is.
  **There is no separate `JsonEntry` and no hand-written serialization anywhere in this module**:
  `MetaData` is a `union(Kind)`, which `std.json` reflects over in both directions, and `Uuid`
  carries `jsonStringify`/`jsonParse` hooks. Reading is `std.json.parseFromSliceLeaky([]Entry, …)`; writing is
  `std.json.Stringify.value(…)`. Struct field names *are* the JSON keys — renaming a field
  renames the key, and `test "registry round-trips through json byte-for-byte"` fails if the two
  ever disagree. Adding a metadata field therefore needs no serialization code at all.
- Because `kind` is `metadata`'s active tag rather than a sibling field, a kind that disagrees
  with its metadata is unrepresentable. Don't reintroduce a `kind` field. Likewise there is no
  `artifact_path` — that's derived from kind + `source_path` and belongs to the manifest only.
- Compiler inputs that aren't authored in the registry (the target environment, the optimize
  mode) are decided by `build/internal/shaders.zig`, deliberately *not* `MetaData` fields, so they can't
  leak into `registry.json`.
- `AtlasLayout.zig` — the sprite-atlas layout format, which is **Aseprite/TexturePacker JSON, adopted
  rather than invented**. Aseprite, TexturePacker, Free Texture Packer, Phaser and PixiJS all
  speak it, so an artist's export drops in with no translation layer, and it is JSON so `std.json`
  derives it like everything else here. Field names are the format's spelling — `spriteSourceSize`,
  `sourceSize`, `frameTags` — which is why they are camelCase in Zig; renaming one would rename a key
  we do not own.
  - **Animation is read as Aseprite writes it**: each frame's `duration` in milliseconds (100 when an
    exporter leaves it out, Aseprite's default), and `meta.frameTags` — a named run of frames, `from`
    to `to` inclusive, played `forward`, `reverse`, `pingpong` or `pingpong_reverse`, and `repeat`ed
    a number of times written **as a string**, absent or "0" for forever. Both were carried over by
    `ignore_unknown_fields` until something played them. Refused: a tag outside the frames or back to
    front, a tag named twice (`AtlasDuplicateTag` — a name is what authored data finds it by), a repeat
    that is not a number and a frame of no time. Each refusal is tested and inverted.
  - **An atlas is one asset that owns its page**, not a texture plus a layout referencing it.
    `meta.image` names the page relative to the layout's own directory (the rule Spine documents),
    so one registry entry installs two artifacts and `Manifest.Entry` still carries one
    `artifact_path`. The alternative has no referential integrity — a bare uuid the registry never
    validates — leaves the page separately addressable as a sprite, needs two names and two loads
    for one lifetime, and breaks under a future packer where the page is a build *output*.
    Godot's `AtlasTexture` and Unity's Sprite sub-assets do model each region as its own asset, but
    they generate those from an editor; a hand-authored central registry cannot.
  - **Its normal map is a second page, named in the registry** (`MetaData.normal_map`): an image the
    page's size laid out as it is, beside the layout and checked so (`pages.isBeside`), installed
    with it, loaded linear whatever `color_space` says. In the registry and not in the layout's
    `meta`, because Aseprite and TexturePacker write the layout and know nothing of normals: it is how
    the art is imported, which is what metadata says. One page per atlas rather than a texture per
    sprite, so every sprite and every tile drawn from the atlas has its normal with no per-sprite data.
  - **The first optional metadata field**, so the registry and the manifest leave an unset one out
    (`emit_null_optional_fields = false`) rather than writing `"normal_map": null` into every atlas
    entry; its default fills it on the next read. Round-trip tested both ways, inverted.
  - **`rotated` does not record its direction.** Clockwise versus counter-clockwise is an exporter
    setting with no JSON field, so clockwise is a convention *we pick*. `frame.w/h` are the
    **unrotated** dimensions, so a rotated frame occupies `h × w` in the page — that much follows
    from TexturePacker's own example, where a rotated frame's `frame` matches its
    `spriteSourceSize` rather than being transposed. Both halves are pinned by tests that were
    checked to fail when inverted, not merely to pass.
- `registry.json` is the **source of truth**: hand-authorable, committed, and edited by
  `asset_registry add`/`remove` rather than declared anywhere else.
- **`Registry.parse` rejects unknown fields**, which makes removing a `MetaData` field a breaking
  change with no migration path: every existing `registry.json` carrying it fails with
  `UnknownField` until edited. Found the honest way — dropping `texture.usage` broke seven tests
  whose inline fixtures still had it. Strictness is still right, because it catches `"color_spce"`,
  but a field removal has to carry the data edit in the same commit.
- **`texture.usage` was removed for being read by *nothing*** — not the build, not the runtime, and
  `.normal`/`.data` were never constructed. That is a different case from `shader.stage`, which
  the build genuinely reads and which rides into `manifest.json` as the accepted cost of one
  shared `MetaData` union (see `Manifest.zig`'s header). `color_space` is the field that survived
  because it has a real reader: `AssetManager` picks `r8g8b8a8_srgb` versus `_unorm` from it, and
  it is the one the sRGB trap in `src/runtime/CLAUDE.md` is about. Putting `usage` back when
  compression lands is one
  field plus a generated flag — removing it cost no capability.
- **The registry is tool-authored, not build-declared, and that reversed an earlier design.**
  `examples/platformer/build.zig` used to hold a `[_]assets.AssetSpec` slice that `Registry.sync` reconciled
  into the file, driven by `zig build update-registry`. It worked, and it cost: a generated
  declaration `WriteFile`, a cached sync `Run`, a `std.Build.Step.UpdateSourceFiles` step, prune
  semantics for entries the slice omitted, and two descriptions of the same assets that a command
  had to keep agreeing. All of that to do what `add` does in one call.
  - The deciding argument is not the machinery, it is the **interface count**: an editor will want
    to add assets too, and it is not going to edit a Zig build script. One tool that owns the
    registry serves the build, the command line and a future editor identically.
  - What the declarative form had going for it, and what was given up: a fresh checkout could
    reconstruct the whole registry from Zig, and asset metadata was type-checked at compile time.
    The second half is recovered — `add`'s flags are generated from `MetaData` and converted
    against the real types, so a bad value is rejected at the point of entry instead of compiling
    and loading wrong.
- **One anchor for every asset path: the directory `registry.json` lives in.** Both the path you
  type and the path stored are relative to it, with no cwd fallback and no second convention. The
  restriction is the point — **the path you type is the path stored, verbatim**, so there is no
  relativization, no `std.fs.path.relative`, and nothing that can disagree with itself.
  - That is why the asset tree sits *beside* `registry.json` (`examples/platformer/assets/{registry.json,
    textures/, atlases/, scenes/, tilemaps/, prefabs/}`) rather than under a `src/` level. The alternative was
    prefixing every `source_path` with `src/`; moving the tree instead left the committed registry
    byte-identical.
  - It also removed `AssetInfo`'s `root`/`source_root_path` pair, which the root `CLAUDE.md` used
    to list as a known hazard: both are `dirname(registry_path)` now, so `AssetInfo` carries
    `registry_path` and nothing else about paths, and `--source-root` never had to exist on the tool.
  - The cost is real but small: `--texture=textures/hero.png` is anchor-relative, so it will not
    tab-complete from the repo root.
- **Cross-asset references: the format already allows them; `source_path` must not become a
  union.** `Uuid` carries `jsonStringify`/`jsonParse` hooks and `MetaData` is a `union(Kind)` that
  `std.json` derives, so any kind can declare a reference field with no change to `Entry`,
  `Registry` or `Manifest`. That is why deferring this is not a one-way door.
  - A reference is **additive to** `source_path`, never an alternative: every plausible case keeps
    a file of its own — an atlas referencing a texture still has its layout, a material still has a
    material file — so a `union { path, uuid }` would force one out. Godot stores both, keeping the
    path alongside the UID as a fallback.
  - **Registry uuids are authoring identity; manifest paths are what ships.** Godot reached the
    same split independently: its UIDs "only support in-editor referencing… when a game is
    exported, UID paths become invalid, meaning the only out of the box option is file paths."
    A reference therefore belongs on the registry side.
  - **Prefer ownership to reference.** An atlas owns its page; a font should own its page for the
    same reasons (see `AtlasLayout.zig` above for the four). A reference is right only when two entries
    genuinely *share* a third — several materials and one normal map is the canonical case, and
    nothing on the priority list is one.
  - What is missing is **validation, not expressiveness**: `validate` checks only duplicate names
    and uuids. When the first reference arrives, declare it with the **kind-typed handles that
    already exist** (`TextureHandle` is `Uuid(.texture_asset)`, hooks included) rather than a bare
    `Uuid`, so validation derives the expected kind from the field's type instead of being told —
    then extend `validate` to check it resolves, is the right kind, and forms no cycle.
- `Manifest.zig` — `Manifest`/`Manifest.Entry`, generated from a `Registry` by `fromRegistry`
  and never hand-authored. The `shaders/<name>.spv` / `textures/<name>` / `atlases/<name>` /
  `scenes/<name>` / `tilemaps/<name>` / `prefabs/<name>` / `fonts/<stem>.json` scheme lives in `format/artifact_path.zig`
  (`artifactPath`), beside `manifest_file_name` — **the single definition**, called both
  when writing `manifest.json` and when deciding where the build writes artifacts, so the two
  cannot drift. It sits in `format/` rather than here because the build needs it and cannot import
  this file.
  - `pagePath` (an atlas's or a font's page) is in the same file for the same reason, and because the rule it encodes —
    the page image sits beside its layout, named by `meta.image` — has three callers that must
    agree: the build copying the page beside the layout artifact, the build resolving the page's
    *source*, and the asset manager deriving the page from `Entry.artifact_path` at load time. It was
    written out twice before, in the build and in the loader.
  - **`fromRegistry` takes an `artifact_root: ?[]const u8`**, and that is what lets a default
    build install `manifest.json` without the artifacts beside it: `null` leaves paths relative
    for a packaged build, a root makes them absolute into the build cache. The join lives here
    rather than in `asset_registry` so path construction stays beside `artifactPath` where it is
    tested, and the tool contributes no path code of its own. A common prefix cannot disturb the
    sort by `artifact_path`.
- **`Registry.deinit` and `Manifest.deinit` have no callers and stay anyway.** Every consumer
  passes an arena, exactly as `parse` instructs, so neither is reachable — but both are correct
  with a gpa, and deleting them would make these types arena-only by omission rather than by
  design. Recorded so they are not re-deleted as dead.
- **Any write rewrites every entry through the *current* `MetaData`.** `Registry.write` stringifies
  the whole slice, so adding a metadata field and then running any `asset_registry` command migrates
  the entire file to include it at its default. That is the behaviour you want for a schema
  change, and it also means you cannot try a temporary field out without dirtying
  `registry.json` — `git checkout` it afterwards.
- **`utils.Uuid`'s `uuid_tag` is unread and must not be removed.** It is the only thing that *uses*
  the `tag` parameter, and without a use the compiler rejects the parameter — taking with it the
  distinct types that stop a `ShaderHandle` being passed where a `TextureHandle` belongs.
- **The manifest must never carry authoring identity**, and `test "the manifest carries nothing
  the runtime does not read"` pins the three that matter. One field does ride along that nothing
  at runtime reads — `shader.MetaData.stage`, which exists for the compiler — because
  `Registry.Entry` and `Manifest.Entry` share one `MetaData` union. Splitting them would cost a
  second union, a conversion and a per-kind switch, which is the "second shape to drift" the
  single union exists to prevent, so the sharing stays and this is recorded rather than fixed.
- `Entry` is `{ artifact_path, metadata }` —
  no `uuid` (that is the map key), and no `name` or `source_path`. Those are *authoring*
  concepts: a name exists so developers can write `asset_names.test_texture` instead of a uuid,
  and that file is generated from the **registry**. Neither appears in the JSON either. Don't
  reintroduce them without a runtime consumer; `test "the manifest carries nothing the runtime
  does not read"` fails if you do.
- `entries` is an `AutoArrayHashMapUnmanaged(Handle, Entry)` keyed by the **kind-tagged**
  handle, so a hit on `.{ .texture = h }` can only be an entry whose metadata tag is `.texture` —
  the key is derived *from* that tag when the manifest is built. Wrong-kind lookups miss instead
  of needing a runtime check, which is why the asset manager has no `AssetKindMismatch` error and
  no index of its own. `ArrayHashMap` (not `AutoHashMap`) because insertion order keeps `write`
  deterministic.
- Serialization: `Entry` is still fully derived in both directions. Only the **container**
  hand-writes anything — the uuid-as-key — and it does so *reflectively* over `Entry`'s fields
  (`inline for (@typeInfo(Entry).@"struct".fields)`), so adding a field still needs no
  serialization change and there is no second shape to drift. `parse` uses
  `ignore_unknown_fields` so an element may carry the `uuid` key `Entry` lacks.
- One `manifest.json` *shape* for every install kind — there is nothing in it to strip. What
  differs is only how its paths read: absolute into the build cache for `.default`, relative for
  the packaged kinds. See `app/install.zig` in `build/CLAUDE.md` for why.
