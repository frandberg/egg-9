# src/assets/

Module `asset` — the asset vocabulary and both file formats, in two layers split by whether a thing
needs an asset's *identity*. The root `CLAUDE.md` holds the build commands and the project-wide
design principles; `build/CLAUDE.md` holds the build graph that consumes these formats, and
`src/tools/asset_registry/CLAUDE.md` the executable that writes the registry.

## The two layers

- **`src/assets/format/` is pure `std` and no file in it may ever gain a named import.** That is
  load-bearing, not stylistic — `build/assets/assets.zig` and `build/internal/shaders.zig`
  `@import` these files by relative path, and build.zig's own compilation can resolve nothing but
  `std`: a named module cannot be injected into it, because modules only exist once `build()`
  runs. The invariant is what lets the build graph *share* `Kind`, `MetaData`, `AssetSpec` and the
  artifact-path scheme instead of re-implementing them. Check with
  `grep -rn 'const .* = @import' src/assets/format/ | grep -v '"std"' | grep -v '\.zig")'` — it
  must report nothing. It matches the declaration rather than `@import("`, because that pattern also
  matches comments that mention an import. Formats only: *producing* artifacts is not here — the
  build does it with its own cached primitives, a tool's `Run` for shaders, images, fonts and models
  and `addCopyFile` for the rest (`build/assets/assets.zig`).
- **Everything above `format/` — the handles, `Registry`, `Manifest` — imports `utils` (for `Uuid`),
  so the build graph cannot see it at all.** It reaches those through `asset_registry` instead; see
  `src/tools/asset_registry/CLAUDE.md`. The directory split is what makes the purity rule checkable
  with one grep rather than being a claim about a file list.
- **`Uuid(tag)` lives in `utils`, not here**: identity is not an asset concept. Serialized entities
  need the same generic, and reaching it as `@import("asset").Uuid` would be backwards layering.
  `utils` being a named module is a real obstacle — it is exactly what puts `Registry`/`Manifest` out
  of the build's reach — and `asset_registry` is the answer to it. Not a relative import of
  `src/utils/uuid.zig` from build scripts: that works only by moving the "never a named import"
  constraint onto that file for good, where nobody would expect it.

## Kinds, handles and metadata

- `Kind` (texture/shader/atlas/scene/tilemap/prefab/font/animator/mesh/collision_mesh/sound/rig/rig_clip); `Uuid` (a kind-less asset id, what the
  file format stores) and the kind-typed `Handle`/`TextureHandle`/`ShaderHandle`/`AtlasHandle`/
  `SceneHandle`/`TilemapHandle`/`PrefabHandle`/`FontHandle`/`AnimatorHandle`/`MeshHandle`/
  `CollisionMeshHandle`/`SoundHandle`/`RigHandle`/`RigClipHandle` built from it (`Handle.fromUuid`), which
  exist for type safety at *use* sites rather than in the file format; per-kind `MetaData`
  (`shader.zig`: stage and entry point; `texture.zig` and `AtlasLayout.zig`: color space, pixels per
  unit, filter, mipmaps and compression; `font.zig`: bake size, distance range and charset; `scene.zig`: its
  collections file, if it has one; `mesh.zig`: how many simpler levels and whether clusters;
  `Tilemap.zig`, `prefab.zig`, `collision_mesh.zig`, `sound.zig`, `Rig.zig` and `RigClip.zig`: nothing) — plain data only; the compiler and the baker are external,
  invoked by the build.
- **Compiler inputs that aren't authored in the registry** (the target environment, the optimize
  mode) are decided by `build/internal/shaders.zig`, deliberately *not* `MetaData` fields, so they
  can't leak into `registry.json`.
- **A metadata field has a reader.** `color_space` has one: the baker writes `rgba8_srgb` versus
  `_unorm` from it, the asset manager checks the texture against it, and it is the field the sRGB trap
  in `src/runtime/CLAUDE.md` is about.
  `shader.stage` has the build, and `compression` the baker and the loader alike. A field nothing reads
  — a texture's intended usage, say — does not go in until something consumes it; adding one then is a
  field plus a generated flag, so leaving it out costs no capability.
- **Empty metadata rather than speculative**, for scenes, prefabs, tilemaps, rigs, rig clips, collision meshes and sounds alike, because the two
  directions are not symmetric: adding a field later costs nothing, removing one breaks every
  registry that carries it (`Registry.parse`, below). `{"scene": {}}` is what an entry looks like,
  pinned by the registry round-trip test.
- **Textures and atlases say what scale their art is drawn at: `pixels_per_unit`** (default 100),
  a property of the art like its color space — so every program sizes it alike rather than each
  declaring a `world_per_pixel` and agreeing by hand. `Registry.parse` and `Registry.write` refuse a
  scale that is not positive and finite (`validatePixelsPerUnit`), so the tool cannot write a registry
  the next build would choke on.
- **They say how they are sampled too: `filter`** (`linear` or `nearest`, default `linear`). Pixel
  art is drawn `nearest` and a painting `linear`, and that is the art's, not the app's: as a renderer
  setting, one app could not mix the two, and a second program drawing the app's art would have to be
  told it. Loaded, it is `Gpu.Sampler.Filter` on `core.Assets.Atlas` and `core.Assets.Texture`.
- **And whether they are mipped: `mipmaps`** (default `true`), for the same reason — anything a camera
  can zoom out from wants mipmaps, an image only ever shown at its own size does not, and which it is
  is the art's. The levels are baked into the texture (below); an atlas page gets only as many as its
  padding allows.
- **And whether they are block-compressed: `compression`** (`bc7`, the default, or `none`): BC7 is a
  quarter of the bytes on disk and on the device and close to the art, but lossy — a texel may move a
  few steps, an edge's alpha more — so art that must stay exact, pixel art drawn `nearest` or a lookup
  table, says `none`. The art's again, for the reason `filter` is. An atlas's normal map follows its
  page. Not for a font's page, which stays a byte a texel (`src/tools/asset_baker/CLAUDE.md`), nor a
  mesh's pages, a model's images, which are always BC7: a model's registry entry has nothing to say of
  each image.

## Baked textures

- **Every image the runtime loads is a baked texture** (`format/TextureImage.zig`, `egg9.texture`): a
  texture asset, an atlas's page and normal map, a font's page, a mesh's pages. Its texels ready to
  upload — every mip level, largest first, rows of texel blocks top first, tightly packed — behind a
  header of eight magic bytes and six little-endian `u32`s: version, format, width, height, levels,
  and a zero. The
  baker writes it (`src/tools/asset_baker/CLAUDE.md`); the loader reads it in place and copies the
  levels into one upload.
  - **Binary, not JSON with a buffer beside it**: one file of texels, nothing in it a person edits, and
    a header the loader checks with no parser. Its own envelope — magic and version — refuses what is
    not one (`TextureImageUnrecognized`, a PNG where an artifact should be, say) and a version another
    build wrote (`TextureImageVersionUnsupported`), as `format/envelope.zig` does for the JSON formats.
  - **`parse` checks everything a reader relies on**: a known format, a size of at most `max_side` on
    a side, no more levels than the chain has, and the length exactly what they make
    (`TextureImageLengthMismatch`) — so `level` slices the bytes with no check of its own.
  - **The format is the color space's and the compression's, written in the file**: `rgba8_srgb` or
    `rgba8_unorm` for color, `bc7_srgb` or `bc7_unorm` for it compressed, `r8_unorm` for a distance
    field. `chooseColorFormat` is the one answer to which a color texture's metadata asks for, the
    baker's and the loader's alike; the loader checks the file against it rather than trusting either
    alone (`src/runtime/CLAUDE.md`).
  - **A level is rows of its format's blocks** (`Format.block`): a texel uncompressed, 4×4 texels in
    sixteen bytes for BC7, a level's edge rounded up to whole blocks — what the GPU interface uploads
    as it is (`src/core/CLAUDE.md`).
  - **The mip chain is the one definition** (`computeLevelSize`, `countLevels`, `countBytes`): each
    level half the last, rounded down, no side under one. `Gpu.Texture`'s chain arithmetic forwards
    here, so what the baker lays out and what the device allocates agree.
  - **BC7, not ASTC or ETC**: what every desktop GPU samples and Metal on Apple silicon does too. A
    platform that lacks it is a `Format` of its own, chosen by the build for its target.

## Baked sounds

- **A sound is baked** (`format/SoundClip.zig`, `egg9.sound`): its frames of little-endian 16-bit
  samples, interleaved, at the rate its source was recorded at, as `core.Audio.createSound` makes a
  sound of them, behind a header of eight magic bytes and six little-endian `u32`s — version, format,
  channels, rate, frames, and a zero — shaped as `TextureImage` is, for its reasons: one file of
  samples, nothing in it a person edits, a header checked with no parser, its own envelope refusing
  what is not one (`SoundClipUnrecognized`) and another build's version
  (`SoundClipVersionUnsupported`). The baker writes it from a WAV or an Ogg Vorbis file
  (`src/tools/asset_baker/CLAUDE.md`).
  - **`parse` refuses whatever the mixer would**: a format other than `pcm_s16`
    (`SoundClipFormatUnknown`), no channel or more than two (`SoundClipChannelsUnsupported`), a rate
    outside 8 to 192 kHz (`SoundClipRateOutOfRange`), no frame (`SoundClipEmpty`) — each
    `core.Audio.createSound`'s own refusal, its bounds restated because `format/` is pure `std` — and a
    length not exactly what the frames make (`SoundClipLengthMismatch`). So a clip that parses is one
    a sound is made from without a second check.
  - **At the source's own rate, not the mixer's**: a voice resamples its sound to the mixer's rate as
    it plays, which pitch needs anyway, so baking at 48 kHz would be a second resampling.
  - **16-bit, uncompressed, whole**: a sound is made from all its frames at once — music too, some
    10 MB a stereo minute — and nothing is streamed. A compressed or streamed sound is a new `Format`
    and a version.
  - **Samples are read through `readSamples`**, not as `i16`s in place: the file says little-endian,
    and a slice of the file's bytes is aligned to nothing in particular.
- **A sound is a kind of its own, registered from its source** (`asset-reg -- add
  --sound=sounds/jump.wav`, a WAV or an Ogg Vorbis file) and baked by the build into
  `sounds/<stem>.sound` (`artifact_path.zig`): named for its stem, as a font is, so `jump.wav` and
  `jump.ogg` are one artifact, refused like any other pair (`isSameArtifact`). Its metadata is empty
  (`sound.zig`): its channels and rate are its source's, and nothing reads a field — a volume, a
  loop point — that would be the art's to say.

## Scenes and prefabs

- **A scene is an asset copied as authored, and its metadata is empty.** Its components belong to
  the engine (`engine.scene.storage` reads and writes the file, `engine.scene2d` and `engine.scene3d` name the components); the
  asset pipeline registers, copies and names the file, and an app reads it as bytes through
  `Assets.loadScene`/`sceneBytes`.
  - **The envelope and the entities' tags are here (`format/scene.zig`); the components are not.**
    `Format` — `scene2d` or `scene3d`, each its `"format"` name — and `format_version` live here, so the
    one definition is one the build can see too,
    and `checkEnvelope` is the one check of them — the build's reader and `engine.scene.storage`' load both
    call it, and agree on a version kept as text. It is the scene's naming of `format/envelope.zig`,
    the one check of the `"format"`/`"version"` envelope every format of ours opens with — a scene, a
    tilemap, a baked font, and an app's own files through `asset.envelope` — each naming its failures
    its own way (`TilemapFileUnrecognized`, …). `readEntityTags` reads the envelope and each
    entity's uuid and `tag` — nothing else — for the build to generate a constant per entity, refusing
    an empty tag (`error.TagEmpty`) and an entity with none (`error.EntityUntagged`): every entity of a
    scene has a tag, since it is what code and an editor know the entity by. An override entry is not
    an entity and has none (`override_component`, checked against the engine's like the tag's key).
    `readPrefabEntityNames` is the same read for a prefab. `findTagConflicts` is the one statement of the rule that a tag is
    one entity's, returning every shared tag with every entity using it — values, not an error, which
    carries no payload — and `engine.scene` applies it to a scene in memory. The key `tag_component`
    is checked against the engine's component at compile time.
  - **A 2D and a 3D scene are one asset kind, told apart by their file's `"format"`** (`Format`): the
    same envelope, entity layout, tags and registry entry, holding the engine's components of that
    kind. A reader of one kind refuses the other's file by name (`error.SceneOfAnotherKind`) — a 2D
    scene's load, the editor's document — not as no scene at all, which would send its reader looking
    for a broken file; the build reads tags from either, so a 3D scene's entities are named as a 2D
    one's. In the file alone, not in the registry: a kind of its own would be a second set of handles,
    registry flags and editor paths for what is the same file shape.
  - **The build does not check a scene's components.** `format/` is pure `std` and cannot import the
    engine, and restating the check here would be a second definition of the format. A malformed
    component fails at `Scene2D.parse`, whose `Diagnostics` names the field and entity — a better error
    than the build could give.
  - **`EntityUuid` is here too** (`handle.zig`, beside the asset handles): an authored entity's
    identity is the scene format's vocabulary, as an asset's `Uuid` is the registry's, and the
    generated entity names import only this module. So are a prefab's entities' (below).
- **A prefab is a scene file holding a tree of entities** — a root and the entities under it,
  nested instances and their override entries among them — registered as a kind of its own
  (`asset-reg -- add --prefab=prefabs/coin.json`), copied as authored to `prefabs/`, and read as bytes
  (`Assets.loadPrefab`/`prefabBytes`). The format is the scene's, so there is nothing here to parse or
  check, and nothing new for the serializer, the clipboard or an inspector to learn; `engine.scene2d`
  reads it and keeps its rules (`checkPrefab`). Its uuids identify the prefab's entities only: an
  instance's entities are made from them, under uuids of their own. So what is outside the file names
  one as a **`PrefabEntityUuid`** — the same uuid the file keys it by as an `EntityUuid`, typed apart
  (`Uuid.as`) — and, with its prefab, as an **`asset.PrefabEntity`**, what the generated names hold:
  Unity's asset GUID and local file id. The file itself stays a scene file, keyed by `EntityUuid` like
  any other, so the serializer, the store and the editor's documents need nothing new. The loader reads both kinds through one function (`readSceneFile`). A kind of its own rather
  than a scene with a flag, so an entity can name it by a typed handle (`PrefabHandle`) and the
  registry lists prefabs apart from levels.

## Animators

- **An animator is a file of the engine's format, as a scene is** (`format/animator.zig`), registered
  as a kind of its own (`asset-reg -- add --animator=animators/player.json`), copied as authored to
  `animators/`, and read as bytes (`Assets.loadAnimator`/`animatorBytes`): states, parameters and
  transitions, which `engine.animation` defines and `engine.scene2d` reads and writes.
  - **Here are the envelope and the parameters' names and kinds, never the rest**
    (`checkEnvelope`, `readParameters`, each kind its value's tag — `{"bool": …}`, `{"float": …}`,
    `{"trigger": {}}`), so the build can generate a typed id per parameter without the engine,
    which it cannot import.
  - **The ids are this module's** (`handle.zig`): `BoolParameter`, `FloatParameter` and `Trigger`,
    each the animator's handle and the parameter's index — what the generated
    `<animator>_parameters` holds, as `PrefabEntity` is what `<prefab>_entities` holds — typed apart
    so a float is never set on a bool.

## Collections

- **A scene's collections are a file of their own beside it** (`format/Collections.zig`):
  `{"format":"egg9.collections","version":1,"collections":[{"name","entities":[<uuid>…]}]}`, named
  ordered lists of the scene's entities — every coin of a level — so code treats them as one (the
  generated `<scene>_collections`, an array per collection) and still names each by its tag.
  - **Authoring data only, so not in the scene file**: the runtime never asks what collection an
    entity is in, so the scene file stays exactly `engine.scene2d.Scene2D` deserialized, and nothing
    loads this one. The build generates names from it and an editor keeps it in step with its scene.
  - **Paired through the registry, not by a naming rule**: the scene's metadata names it
    (`scene.MetaData.collections`, relative to the registry as every source path is), so a scene
    renamed or moved keeps its collections, and the build and an editor find them the same way. No
    artifact; and **`Manifest.fromRegistry` leaves the path out**, since the manifest carries nothing
    of authoring (below), pinned by its test.
  - **Authored order, entities in any number of them**: an array of collections, each an array of
    uuids, written one uuid per line, so a member added, removed or moved is a one-line diff.
  - **`parse` reads; it does not judge** — `findProblem` says what is wrong and where (a name that is
    no identifier or is taken, an entity that is no uuid or is listed twice), a value rather than an
    error, so the build names the collection and the entity and fails, and an editor drops what it
    cannot keep. That a listed entity is the scene's is the build's to check, against the tags it
    reads (`src/tools/asset_registry/CLAUDE.md`).
  - `uuid_text.zig` is the one check that text is a version-4 uuid, which this file and a tilemap's
    atlas both ask (`format/` is pure `std`, so `utils.Uuid.parse` is out of reach).

## Tilemaps

- **A tilemap is a grid of atlas sprites in a format of its own** (`format/Tilemap.zig`):
  `{"format":"egg9.tilemap","version":1,"atlas":"<uuid>","width","height","palette","cells"}`, cells
  row-major and top row first, `0` empty and `n` naming `palette[n-1]`, each palette entry a sprite
  *name*, whether it is solid, whether it is one-way, and its collider's `inset` from the cell's edges
  in cells, and `cell_size`, a cell's side in world units (default 1). It is what the renderer's
  `Tilemap` and physics' `TilemapCollider` components point at.
  - **Its own format, not a scene component's inline data**, because a level's ground is hundreds of
    cells: inline they would bury every other change in a scene diff, and a tilemap shared by two
    scenes would be two copies.
  - **`cell_size` is the map's, in its file** — not on either component, since the renderer and
    physics both need it (`src/engine/CLAUDE.md`, tilemaps): below both, in what they share. In the
    file rather than the registry because the format is ours, where an atlas's `pixels_per_unit` is
    registry metadata because an artist's PNG cannot carry it. Written always, validated positive and
    finite (`TilemapCellSizeInvalid`), read as 1 when absent.
  - **`one_way` and `inset` make a row of platforms one tilemap entity.** A plank's collider is the
    top three eighths of its cell and lets bodies jump up through it, which whole-cell solid tiles
    could not say. Both are per palette entry, like `solid`, and both mean nothing without it — a
    non-solid entry setting them is `TilemapCollisionWithoutSolid`, not silently ignored. Insets must
    be finite, non-negative and leave something of the cell (`TilemapInsetInvalid`). Absent, they read
    as defaults.
  - **`write` emits every palette field, defaults included**, as `Scene2D.save` writes every component
    field: the file says everything about a tile, and a field's place on its line never moves.
  - **Unlike a scene, the build checks it**: the format is pure `std`, so the build parses each
    tilemap at configure time (`checkSource`) and a malformed one fails `zig build` with the format's
    own error name. The runtime parses it too and hands back the parsed map. What neither checks is
    that the palette's sprite names exist in the atlas — that needs the atlas's layout, and is
    reported (once per name) when the tilemap is drawn.
  - **The atlas is named inside the file, not in the registry metadata**, which stays empty like a
    scene's. Against the reference rule below this is the "genuinely share a third" case — one
    tileset, many maps — but the reference belongs with the cells because the file is what an
    editor's tile brush writes, cells and tileset together, and a metadata field would be a second
    place to keep in step with it. The cost is the one stated below: nothing validates that the uuid
    resolves to an atlas until the tilemap is drawn. The format checks that it is a version-4 uuid —
    everything `Uuid.parse` checks, restated because `format/` is pure `std` — so a map that loads
    parses its atlas at every use without failing.
  - **Names, not atlas indices, in the palette**, by `SpriteRef`'s rule: a name survives a re-export
    in another order.
  - **`write` puts one grid row per line**, so painting a tile is a one-line diff, and parse-then-write
    is byte-identical (tested).
  - **Any map `validate` accepts writes a file `parse` reads back as the same map, to the byte** —
    fuzzed over maps built at random, floats by their bits. That is what refuses a sprite name that is
    not UTF-8 (`TilemapSpriteNameNotUtf8`): JSON cannot hold it, so `write` would make a file `parse`
    refuses. `validate` is the one statement of what a file may hold, so whatever it accepts must
    survive the file.
  - **`clone` copies a map into an allocator of the caller's**, strings and cells included — how a
    loaded map, which is immutable, is taken to be changed. Its test frees the source before writing
    the copy, so a clone sharing the cells or the names reads freed memory.

## Rigs

- **A rig is a 2D skeleton in a format of its own** (`format/Rig.zig`, `egg9.rig`): bones, each
  relative to its parent and after it in the file, the slots its parts are drawn in, in order, and the
  parts — atlas sprites or shapes placed on a bone, with named points. **A rig clip is one animation of a rig**
  (`format/RigClip.zig`, `egg9.rig_clip`): tracks per bone and per slot relative to the rig's pose,
  draw orders and events, each key eased. Two kinds (`asset-reg -- add --rig=rigs/knight.json`,
  `--rig-clip=rigs/knight_attack.json`), copied as authored to `rigs/` and `rig_clips/`, parsed by the
  build and the loader alike and handed back parsed (`Assets.rig`, `Assets.rigClip`), as a tilemap is.
  - **A clip is an asset of its own, not a list inside its rig**, so a rig gains moves without its file
    changing and a game loads the moves a scene uses, not every one.
  - **The atlases are named inside the rig, and the rig inside each clip, by uuid**, not in the
    registry's metadata, which stays empty. Against the reference rule below this is the "genuinely
    share a third" case twice over — many clips share one rig, as many maps share one tileset — and
    the reference belongs in the file for the tilemap's reason: the file is what the tool that authors
    it writes, and a metadata field would be a second place to keep in step with it. Each format
    checks only that the text is a version-4 uuid (`uuid_text.zig`).
  - **A part may be a mesh** (`Rig.Mesh`): its sprite as triangles over vertices placed on the
    sprite's image — given with their triangles, or a grid over the whole sprite — and **weighted** to
    bones by hand (`weights`, at most four a vertex, summing to 1), by a skin worked out at rest from
    how near each listed bone's segment is (`skin`), or by neither, when the slot's bone moves it as it
    moves a quad. A weighted mesh names the bone it is laid out on, so its placement means what a
    quad's does, relative to a bone. **A clip deforms a mesh** (`RigClip.DeformTrack`), an offset per
    vertex in the part's own frame, keyed under a slot and eased like every key. Spine's model, which
    is what an artist's tool writes and what punchy squash and stretch needs: a quad turns and scales,
    a mesh bends.
    - **Vertices are in the sprite's pixels, y down, as the image is**, not the part's frame: what an
      artist places on the art, and what a renderer samples. The part's frame — centered, +y up — is
      derived where the sprite's size is known (`engine.rig2d.Skeleton`), which the format is not:
      that a vertex lies on its sprite is checked there, as a sprite's existence is.
    - **A grid is a mesh of its own shape**, not vertices a tool writes out, so the squash-and-stretch
      case — a body bent along a bone — is three numbers in the file.
    - **What a weight or a skin names is checked in the rig** (`validate`); what a deform names — a
      mesh of the rig, with as many vertices as it has offsets — is `checkAgainst`'s, as every name a
      clip holds is.
  - **A part may be a shape instead of a sprite** (`Rig.Shape`, version 8): a rounded box or an
    ellipse in one flat color, laid along the part's x axis from its head at the attachment's place to
    its tail `length` on, reaching `overlaps` before the head and past the tail, `widths` wide at each
    end — what a figure's proportions are built from on its bones before any art exists, a capsule
    limb, a tapered torso, an egg of a head, and later given a sprite in its place with the slots and
    clips naming it unchanged. **A part of its own kind, not a sprite stand-in**: a game loads and draws
    it as it is, with no conversion, so a rig built in shapes runs before its art does.
    - **One struct, exactly one of a sprite (`atlas` and `sprite`) or a `shape`**, as a constraint is
      one of two kinds (`RigAttachmentKindInvalid`); a shape has no mesh (`RigShapeMeshUnsupported`),
      a mesh being a sprite's triangles, and a clip's deform of one is refused as a quad's is
      (`Mismatch.What.deform_not_mesh`). Everything else a part does — slots, attachment keys, a
      game's swap, points, a group's silhouette — a shape does unchanged.
    - **Two kinds, `rounded` and `ellipse`**: a capsule is a rounded shape fully round — `roundness`
      1, its default — a rectangle one at 0, so three looks are two kinds. **Its roundness is a share
      of the largest radius each end takes**: the circle touching the end and both sides, half the
      end's width when the shape does not taper, both ends' made smaller alike where the length cannot
      hold them, and none larger than the shape — a corner whose sides are nearly in line, on a shape
      nearly no length long and steeply tapering, is rounded to no visible effect past that. Not half the end's width alone, which on a tapering shape leaves a flat at a fully
      round end, the sides meeting it at a slant. **A tapering ellipse is an egg** — its half-width at
      each point the ellipse's share of the straight taper's there — rather than refused, as the art
      studio's prototype draws it; a roundness on an ellipse is refused (`RigShapeRoundnessUnused`),
      since it would change nothing.
    - **Its own `length`, not its bone's**: an attachment is any slot's on any bone, so a length read
      from the bone would make one part two sizes in two slots, and the part could not be drawn
      without the slot. What keeps a shape as long as its bone is whoever edits both.
    - **A width at each end and an overlap at each end** (`widths`, `overlaps`, arrays of two, head
      then tail): an upper arm thicker at the shoulder, a torso wider at the shoulders, a limb reaching
      past its joints so neighbors overlap with no gap as the joint bends.
    - **Its color is sRGB hex** (`#rrggbb`, or `#rrggbbaa` with a linear alpha): what a person picks
      and what the art studio's prototype writes, where every other color of the rig is linear RGBA —
      those are an outline's and a tint's, set by number, this one is art. Made linear where it is
      drawn, and multiplied by its slot's tint as a sprite's texels are. A darker far limb is a
      group's tone (`GroupSlot.tone`), not a second color.
    - **What a shape refuses is `Shape.validate`'s** — a length or an overlap below 0 or no span at
      all, a width not above 0, a roundness outside 0 to 1, a color it cannot read — each a
      `RigShape…` error, called by `Rig.validate` and by a running rig taking a shape from the game.
  - **A rig may hold constraints** (`Rig.Constraint`, applied in file order after clips and the game
    have posed the bones): a `transform` constraint eases a bone toward another's transform, channel by
    channel by its mixes, in local or world space — a helper bone keeping a skinned joint from
    pinching — and an `ik` constraint turns one bone, or a parent and its direct child, so the chain's
    end reaches a target bone or one the game sets — a planted foot, a two-handed grip. Spine's,
    DragonBones' and Godot's shape. A clip eases their mixes (`RigClip.ConstraintTrack`), each key's
    values in place of the constraint's own rather than relative to them, since a mix is a weight, not
    a pose.
    - **A struct with two optional kinds, exactly one present** (`Constraint.transform`, `.ik`;
      `kind()`), not a JSON union: the name sits beside the kind, as every other list's does, and the
      file reads as an artist's tool writes it. Neither or both is `RigConstraintKindInvalid`.
    - **The order is checked in the file, not left to a sort at run time**: a constraint reads the
      bones as those before it left them, so one whose target — or a bone above it — a later
      constraint moves is refused (`RigConstraintOrderInvalid`), as is one whose target is a bone it
      moves or under one (`RigConstraintCycle`, a transform's bone its own target included). A
      local-space transform constraint reads its target's own transform, which only setting that bone
      changes, so only that counts for it. An order the runtime worked out would make which
      constraint wins something no file says.
    - **An ik constraint may `stretch` and `compress`** (version 6): stretch along its bones to reach a
      target past them, and shorten along them to land on one nearer than they reach as posed, rather
      than bending further — one bone or a chain, the chain keeping its posed bend
      (`src/engine/CLAUDE.md`, rig2d). Not keyable by a clip, as `stretch` is not: they say how a chain
      reaches, not a weight a clip eases.
    - **What the solver does not do is refused** (`RigConstraintIkOptionUnsupported`): a one-bone ik
      that is soft, and a chain both stretching and soft — rather than read and silently dropped.
    - **A world-space transform constraint moves only a bone inheriting `normal`**
      (`RigConstraintInheritUnsupported`): its local is set from its parent's world so it lands
      where the constraint says, which a bone ignoring part of its parent cannot be made to. **An ik
      chain's child inherits `normal` too**, by the same name: the chain is bent in the frame the
      child takes whole from its parent.
    - **What a constraint track keys is checked against the rig's constraint**: one the rig lacks, and
      a key naming a value of the other kind — a transform constraint keyed with `mix` or `bend`, an ik
      constraint with a transform's mixes — are `checkAgainst`'s (`Mismatch.What.constraint`,
      `constraint_key_mismatched`); a track keyed twice and a mix outside 0 to 1 are the clip's own
      (`validate`).
  - **A rig may group slots into one silhouette** (`Rig.Group`, version 4): drawn flat together,
    outlined around the whole shape, shaded on the side away from the light, edged where a later slot of
    the group lies over an earlier one, each slot toned — faded in from a bone (`tone_gradient`) — its
    edge faded near a bone (`edge_fade`) and casting a shadow onto the group's earlier slots
    (`shadow`). What a chibi figure's body and limbs share under one outline, while its head and sword
    keep the outlines drawn into their art. The slots keep the rig's draw order, a clip's included
    (`engine.rig2d`, `renderer2d/rig/`).
    - **A slot is in one group at most** (`RigGroupSlotRepeated`): the group is what draws it. Its
      order in the group says nothing; the draw order says which slot is earlier.
    - **Every length of a group is in its `unit`** — the rig's pixels, scaled with the figure and the
      zoom as its art is, or the screen's points — widths, offsets and a bone's distances alike, so one
      group never mixes the two. The light is a direction (`light`, degrees) **in the world or in the
      rig's frame** (`light_space`, version 5): the world's by default, so a figure mirrored to face left
      keeps its shade on the scene's dark side; the rig's for art drawn lit from one side and flipped —
      heads drawn for one facing — which the world's light would shade from the side its drawing is lit
      from. A choice of the group's, not a rule, since which is right is how the art was drawn.
    - **A slot may draw no inner edge** (`edge: false`, version 5): the edge a later slot draws on the
      earlier ones it lies over is the later slot's, as its fade is, so a limb whose own line art
      already edges it says so. Not a fade pushed out of reach, which says the same thing by accident.
    - **A clip keys a group's look** (`RigClip.GroupTracks`, clip version 4): its light, eased the short
      way round, and per slot its tone, eased, and whether it draws its inner edge, fades it and casts
      its shadow, which step — what a rig drawn in views needs to light and edge each view. Each key's
      value is in place of the rig's, as a constraint key's is, since a look is not a pose to move from.
      Keyed by name under the group, as the rig's file lists them, so a track reads as the group does.
      **A key of an effect the group has none of is refused** (`checkAgainst`,
      `Mismatch.What.group_effect_missing`) — an edge where its group draws no inner edge, a fade or a
      shadow where the slot has none, a light where nothing falls away from it, no shade and no slot's
      shadow — rather than read and meaning nothing, as a constraint keyed with the other kind's values
      is.
    - **No ids are generated for groups**: nothing a game calls names one yet. A game setting a group's
      look per instance — a team's outline — is the first call that would, and the id comes with it.
    - **At most `max_group_slots` slots a group** (`RigGroupSlotCountUnsupported`) **and
      `max_groups` groups a rig** (`RigGroupCountUnsupported`): a renderer tells slots apart in a byte
      a pixel, and groups in a byte a part. Each refusal of a group is a `RigGroup…` error by name.
  - **A rig may name masks** (`Rig.Mask`, version 7): sets of bones a clip layer is limited to
    (`engine.rig2d`, `src/engine/CLAUDE.md`), each entry a bone and, with `children`, every bone under
    it — an upper body as the torso with its children, legs as two bones. **An entry is an object**
    (`{ "bone": "torso", "children": true }`), as a group's slot is, rather than a bare name beside
    objects, which no reflective parse reads and a tool writes in two shapes. **A list of named masks,
    not an object keyed by name**, as every list of the rig is: a mask's name sits beside what it holds,
    and two masks of one name are `RigMaskRepeated` rather than a JSON key a parser keeps or refuses on
    its own terms. A mask of no bone (`RigMaskEmpty`), naming a bone the rig lacks
    (`RigMaskBoneMissing`) or one bone twice (`RigMaskBoneRepeated`) is refused; which bones a mask holds
    is the format's to say (`Rig.isInMask`), the skeleton taking it to flags once.
  - **A clip's draw-order key places the slots it names** (`RigClip.DrawOrderKey`, clip version 5): the
    rest keep their places in the order under the clip — the rig's, or the layers' below. Anchored
    (`after` or `before` a slot it does not name), its slots are drawn together beside that slot; not,
    they take the places they hold. A key naming every slot is the whole order, as every key before
    version 5 is. Anchored both ways, or on a slot it names, is `RigClipDrawOrderAnchorInvalid`.
  - **Versions grow by what they add**: a rig at version 8 and a clip at version 5 are read from
    version 1 (`envelope.checkEnvelopeVersions`), a version-1 file being a version-2 one without
    meshes or deforms, either a version-3 one without constraints or constraint tracks, a rig of any
    earlier version a version-4 one without groups, any before 5 a version-5 one whose groups are lit
    in the world and edge every slot, any before 6 a version-6 one whose ik constraints neither
    compress nor stretch one bone, any before 7 a version-7 one without masks, and any a version-8
    one without shapes, and a clip before 4 a
    version-4 one without group tracks, any a version-5 one whose draw-order keys have no anchor. The version is
    bumped so that a reader of an older version refuses a file that may hold them by its version, not
    by an unknown field; an older file that holds them anyway is read, since nothing it means changes.
  - **A rig is written in one form** (`Rig.write`), what a tool editing rigs saves — the editor's rig
    document: one bone, slot, part, constraint, group or mask a line, a field left out where it holds
    its default, so a rig written and read back writes the same bytes and an edit to one bone is a
    one-line diff. A hand-written rig in another form is rewritten in this one at its first save.
    `Rig.clone` copies one out of the memory it was read into. Both are `format/plain_data.zig`'s —
    the one deep copy of a format's plain data and the one-line writer that leaves defaults out —
    which the engine's skeletons and the editor's rig file use too, so no copy of either is written
    twice.
  - **The build checks a clip against its rig** (`RigClip.checkAgainst`: every bone, slot,
    attachment, constraint and group it names is its rig's, each slot keyed under a group is that
    group's, each draw order names a slot once and its anchor is the rig's, each deform names a mesh of as many vertices as its
    offsets, each constraint key names its kind's values, and each group key an effect its group
    draws), which the format
    alone cannot: it needs the rig the uuid names, and the build never handles a uuid, so it is
    `asset_registry names`' (`src/tools/asset_registry/CLAUDE.md`), which already reads both files to
    name their parts. A clip naming no registered rig, or an asset of another kind, fails the step the
    same way. What neither checks is that a part's sprite exists in its atlas — that needs the atlas's
    layout, which is for whatever draws the rig to read.
  - **The ids are this module's** (`handle.zig`): `RigBone`, `RigSlot`, `RigAttachment`,
    `RigConstraint` and `RigMask`, each the rig's handle and an index into its list, and `RigEvent`, the
    clip's handle and an index into its event names each once (`RigClip.listEventNames`) — what the
    generated `<rig>_bones`, `<rig>_slots`, `<rig>_attachments`, `<rig>_constraints`, `<rig>_masks` and
    `<clip>_events` hold, as `BoolParameter` is what
    `<animator>_parameters` holds. A `u16`, not the animator's `u8`: a rig carrying several skins'
    parts can have more than 256 of them.

## Fonts

- **A font is a TrueType face baked at build time into a distance-field page and its glyphs'
  metrics** (`asset-reg -- add --font=fonts/Inter-Regular.ttf`). The registry says how to bake it
  (`font.zig`: `bake_size` pixels per em, `distance_range` pixels, `charset` — `ascii` or `latin1`,
  named sets so the flags stay reflective); `asset_baker` does it (`src/tools/asset_baker/CLAUDE.md`);
  what comes out is `FontLayout.zig`'s format.
  - **`FontLayout.zig` is the baked font**: `{"format":"egg9.font","version":2,"page", "page_size",
    "bake_size","distance_range","line_height","ascent","descent","glyphs","kerning"}` — each glyph
    its codepoint, advance and, if it draws, its `ink`: a `plane` (its quad's box from the pen) and a
    `rect` in the page. **Metrics in em units, y up**, so a text's size is one number whatever it was
    baked at; page positions in pixels, top-left, as an atlas's. Glyphs and kerning pairs are sorted
    and validated so (`find`, `findKerning` are binary searches). The baker writes it through `write`
    and the loader parses it: one owner of the format, round-trip tested.
  - **A font owns its page, as an atlas does**, for the reasons the atlas gives below. The page is
    named inside the layout and sits beside it; one registry entry installs both.
  - **`pages.zig` is what every packed page shares**, an atlas's and a font's: the region and size
    types, `isBeside` (a page named relative to its layout does not escape it), `measureGap` and the
    mip rule — as deep as half the smallest gap between regions. Both formats ask the same questions,
    so the answers sit a level below both rather than being written twice. A font's gap counts its
    glyphs' padding (`FontLayout.countMipLevels`): a glyph's padding holds its own distances, fading to
    nothing where its rect ends.
  - **The artifact is not the source**: `fonts/<stem>.json` and its page, a baked texture,
    `fonts/<stem>.texture` (`artifact_path.zig`, `makeFontPageName`), where every other kind keeps its
    source's name, a texture with the baked texture's extension after it.

## Meshes

- **A mesh is a model baked at build time into a layout, a binary buffer and texture pages beside it**
  (`format/MeshLayout.zig`): `{"format":"egg9.mesh","version":5,"buffer","vertex_count","index_count",
  "cluster_count","cluster_triangle_count","bounds","submeshes","materials","textures"}`. The source is glTF 2.0, read by the baker through
  cgltf (`src/tools/asset_baker/CLAUDE.md`); what comes out is ours, so the runtime parses no model
  file and a second source format would be a second reader writing the same layout.
  - **In egg-9's space**: left-handed, +y up, +z forward, meters, every node's placement already in
    the vertices — the baker's conversion — so nothing downstream knows a model's own conventions.
  - **The buffer is the GPU's layout, little-endian**: vertices of three 16-byte rows (`Vertex`:
    position and u, normal and v, tangent), then `u32` indices, then clusters (`Cluster`, five 16-byte
    rows), then the clusters' triangles (`ClusterTriangle`, a `u32` each) — read by address in a shader,
    uploaded as it is. **`validateBuffer` checks every index against the vertex count, and every
    cluster's runs against the indices and the cluster triangles and its corners against its own
    vertices, before upload**: a shader pulling past the end reads outside the buffer, which nothing on
    the device reports.
  - **A submesh is its levels of detail** (`Submesh.levels`): runs of the same buffer's indices over
    the same vertices — the full surface first, each after it with fewer triangles and straying from it
    no less (`deviation`, in the mesh's own units, which a renderer projects to pixels to choose by). A
    simpler level costs its indices alone. One spelling for where a submesh's triangles are: the full
    surface is `levels[0]`, not a range beside the levels.
  - **A large submesh is also a hierarchy of clusters** (`Submesh.clusters`, a run of the buffer's
    `Cluster`s): its full surface cut into clusters of at most `cluster_max_triangles` and
    `cluster_max_vertices` — 128 each, what a renderer makes room for in drawing one, so a larger one is
    refused — groups of them simplified into coarser clusters, and so on up. **A cluster is its own
    vertices and its triangles over them**: a run of the indices naming the mesh's vertices it uses, each
    once, and a run of triangles whose corners are places among those, a byte each — so a renderer
    transforms a vertex the cluster's triangles share once, as an index buffer's reuse would, from data
    a quarter the size of three `u32` corners. The vertices are indices so the baker's vertex ordering
    renumbers them with the levels'; the indices' count is then no multiple of three, each level's still
    is. **Each cluster carries its own deviation and its parent's —
    what simplifying the group it is in gave — each with the sphere it is measured over**, so a renderer
    draws a cluster exactly when its own is within what it allows on screen and its parent's is not: a
    test of one cluster alone, run in parallel, whose answers together cover the surface once with no
    crack. The levels stay beside them, what a renderer without the clusters' passes draws. **The
    deviation of each cluster is no more than its parent's**, which the cut's coverage rests on and
    `validateBuffer` checks.
  - **Materials are glTF's metallic-roughness model**, factors times textures, alpha `opaque` or `mask`.
    No `blend`: a translucent material is refused by the baker by name rather than drawn opaque.
  - **A mesh owns its buffer and pages**, named beside the layout and checked so (`pages.isBeside`), as a
    font owns its page. Each page is a baked texture in the color space of its role — sRGB for base
    color and emissive, linear for the data maps — since one image file says nothing of it; the page
    carries it, so the layout's texture says only how it samples.
  - **`format/gltf.zig` finds the files a glTF reaches** (`findExternalFiles`: its buffers and images by
    `uri`, not embedded, percent-decoded, refused when not beside it), so the build can rebuild a mesh
    when one changes; reading the model is the baker's alone.
  - **The registry's metadata is how many simpler levels the baker may make** (`mesh.zig`,
    `max_simplified_levels`, 4): 0 for a mesh drawn whole at any distance, one whose silhouette an
    artist owns — and whether its large submeshes get clusters (`clusters`, `true`). How its materials
    sample is the model's own, by the rule above.
  - **The artifact is not the source**, as a font's: `meshes/<stem>.json`, its buffer `<stem>.bin` and
    its pages `<stem>_<n>.texture` beside it, all named after the source's stem
    (`artifact_path.zig`, `meshName`), which the build hands the baker. So two meshes of one stem are
    one artifact, refused like any other pair (`isSameArtifact`).

## Collision meshes

- **A collision mesh is a model baked at build time into the triangles a static body collides as**
  (`format/CollisionMeshLayout.zig`): `{"format":"egg9.collision_mesh","version":1,"buffer",
  "vertex_count","triangle_count","node_count","bounds"}` and a binary buffer beside it. Its own format
  rather than a drawn mesh's buffer read again: physics needs corners welded across what a drawn mesh
  splits (a seam, a hard edge), which of its edges are real, and a tree to find triangles near a body —
  each worked out once by the baker, so a load reads the file and does nothing more.
  - **The buffer is read in place**: corners, triangles, tree nodes (`Node`, 32 bytes), then an edge
    byte per triangle, little-endian, in that order so every part is aligned for what it holds.
    `split` hands back the four parts as slices of the bytes.
  - **`validateBuffer` checks everything a search through it relies on**, without allocating: the
    size, every index, every corner finite, the edge bytes, and the tree walked depth first — each node
    the next one, each leaf's triangles the next run, every triangle in exactly one leaf, every box
    holding what is under it, no deeper than `max_depth`. So a search stays inside the buffer and on a
    stack of `max_depth`, whatever file it was handed.
  - **An edge is active or not, by a bit per edge**: a real edge — convex past a small angle, or
    bounding one triangle — or not. What reads a contact on an inactive edge as its triangle's face is
    physics'; the format only says which.
  - **A kind of its own, registered from the same model as a mesh** (`asset-reg -- add
    --collision-mesh=models/ground.glb`): a model drawn and collided is two entries, one per kind, each
    baked from it — or the collision mesh from a simpler model of its own. The registry's metadata is
    empty (`collision_mesh.zig`).
  - **The artifact is named as a mesh's** — `collision_meshes/<stem>.json`, its buffer `<stem>.bin` beside it
    (`meshName`) — in a directory of its own, so one model's mesh and collision mesh never share a
    file.

## Atlases

- `AtlasLayout.zig` — the sprite-atlas layout format, which is **Aseprite/TexturePacker JSON, adopted
  rather than invented**. Aseprite, TexturePacker, Free Texture Packer, Phaser and PixiJS all
  speak it, so an artist's export drops in with no translation layer, and it is JSON so `std.json`
  derives it like everything else here. Field names are the format's spelling — `spriteSourceSize`,
  `sourceSize`, `frameTags` — which is why they are camelCase in Zig; renaming one would rename a key
  we do not own.
  - **Animation is read as Aseprite writes it**: each frame's `duration` in milliseconds (100 when an
    exporter leaves it out, Aseprite's default), and `meta.frameTags` — a named run of frames, `from`
    to `to` inclusive, played `forward`, `reverse`, `pingpong` or `pingpong_reverse`, and `repeat`ed
    a number of times written **as a string**, absent or "0" for forever. Refused: a tag outside the
    frames or back to front, a tag named twice (`AtlasTagRepeated` — a name is what authored data
    finds it by), a repeat that is not a number and a frame of no time.
  - **An atlas is one asset that owns its page**, not a texture plus a layout referencing it.
    `meta.image` names the page relative to the layout's own directory (the rule Spine documents),
    so one registry entry installs two artifacts and `Manifest.Entry` still carries one
    `artifact_path`. The page is baked beside the layout under its image's name and the texture's
    extension (`makeAtlasPagePath`: `meta.image` `hero.png` is `hero.png.texture`), so the layout an
    exporter wrote is installed as it is. The alternative has no referential integrity — a bare uuid the registry never
    validates — leaves the page separately addressable as a sprite, needs two names and two loads
    for one lifetime, and breaks under a future packer where the page is a build *output*.
    Godot's `AtlasTexture` and Unity's Sprite sub-assets do model each region as its own asset, but
    they generate those from an editor; a hand-authored central registry cannot.
  - **Its normal map is a second page, named in the registry** (`MetaData.normal_map`): an image the
    page's size laid out as it is, beside the layout and checked so (`pages.isBeside`), baked
    beside it as the page is, linear whatever `color_space` says. In the registry and not in the layout's
    `meta`, because Aseprite and TexturePacker write the layout and know nothing of normals: it is how
    the art is imported, which is what metadata says. One page per atlas rather than a texture per
    sprite, so every sprite and every tile drawn from the atlas has its normal with no per-sprite data.
  - **An optional metadata field is left out when unset**: the registry and the manifest write with
    `emit_null_optional_fields = false` rather than putting `"normal_map": null` into every atlas
    entry, and its default fills it on the next read. Round-trip tested both ways.
  - **`rotated` does not record its direction.** Clockwise versus counter-clockwise is an exporter
    setting with no JSON field, so clockwise is a convention *we pick*. `frame.w/h` are the
    **unrotated** dimensions, so a rotated frame occupies `h × w` in the page — that much follows
    from TexturePacker's own example, where a rotated frame's `frame` matches its
    `spriteSourceSize` rather than being transposed. Both halves are pinned by tests.

## Game components described

- **A game's own components are described here, for a tool built without the game**
  (`format/game_components.zig`): each component's name and its value's shape — each field's kind
  (a bool, an int with its range, a float, an enum's names, a vector, a color, text of a capacity, an
  asset of a kind, an entity, a struct, an optional, a list) and its default. What the game's library
  exports (`application.library`) and an editor draws widgets from. The data an entity holds is
  `engine.scene.GameComponents`, JSON in its `game` component; this is the shape of that JSON.
  - **Here, not in the engine**: the application contract carries it and names no engine, and pure
    `std` costs nothing. The engine makes it from the game's types (`describe`), since only the engine
    knows its vocabulary by type — a `math.Color`, a handle's kind.
  - **Defaults typed, not as JSON**: an editor shows a field the file leaves out at its default, and
    writes a component it adds from them (`writeDefault`). A shape it does not cover — a union — is
    `.other`, edited as JSON and left out of a default, which the game reads as its type's default.

## Projects

- **A project's `project.zon` has one type, `format/Project.zig`**, which the build reads as
  `@import("project.zon")` (`build/project/project.zig`'s `Description`) and the editor parses at run
  time (`Project.parse`, through `std.zon`). It is a format, pure `std` like the rest of `format/`, so
  the build script can import it by path. **Where the build installs a project's game is answered here
  too** (`findInstalled`: the install step, the executable and the game library, per platform), since
  a tool running the project's build must find what `egg9.project.add` put where, and two statements
  of it would drift.

## The registry

- `Registry.zig` — `Registry`/`Registry.Entry`, the one definition of what a registry entry is.
  **There is no separate JSON entry type and no hand-written serialization anywhere in this
  module**: `MetaData` is a `union(Kind)`, which `std.json` reflects over in both directions, and
  `Uuid` carries `jsonStringify`/`jsonParse` hooks. Reading is
  `std.json.parseFromSliceLeaky([]Entry, …)`; writing is `std.json.Stringify.value(…)`. Struct field
  names *are* the JSON keys — renaming a field renames the key, and `test "registry round-trips
  through json byte-for-byte"` fails if the two ever disagree. Adding a metadata field therefore needs
  no serialization code at all.
- Because `kind` is `metadata`'s active tag rather than a sibling field, a kind that disagrees
  with its metadata is unrepresentable. Don't add a `kind` field. Likewise there is no
  `artifact_path` — that's derived from kind + `source_path` and belongs to the manifest only.
- `registry.json` is the **source of truth**: hand-authorable, committed, and edited by
  `asset_registry add`/`remove` rather than declared anywhere else.
- **`Registry.parse` rejects unknown fields**, which makes removing a `MetaData` field a breaking
  change with no migration path: every existing `registry.json` carrying it fails with
  `UnknownField` until edited — inline test fixtures included. Strictness is still right, because it
  catches `"color_spce"`, but a field removal has to carry the data edit in the same commit.
- **Any write rewrites every entry through the *current* `MetaData`.** `Registry.write` stringifies
  the whole slice, so adding a metadata field and then running any `asset_registry` command migrates
  the entire file to include it at its default. That is the behavior you want for a schema
  change, and it also means you cannot try a temporary field out without dirtying
  `registry.json` — `git checkout` it afterwards.
- **The registry is tool-authored, not declared in a build script.** An editor adds assets too, and
  it is not going to edit a Zig build script: one tool that owns the registry serves the build, the
  command line and the editor identically. A declaration in `build.zig` reconciled into the file
  would cost a generated declaration, a sync run, an `UpdateSourceFiles` step, prune semantics for
  entries it omits, and two descriptions of the same assets to keep agreeing. What a declaration
  would offer — metadata type-checked at compile time — the tool has anyway: `add`'s flags are
  generated from `MetaData` and converted against the real types, so a bad value is rejected at the
  point of entry instead of compiling and loading wrong.
- **One anchor for every asset path: the directory `registry.json` lives in.** Both the path you
  type and the path stored are relative to it, with no cwd fallback and no second convention. The
  restriction is the point — **the path you type is the path stored, verbatim**, so there is no
  relativization, no `std.fs.path.relative`, and nothing that can disagree with itself.
  - That is why the asset tree sits *beside* `registry.json` (the examples' `assets/{registry.json,
    textures/, atlases/, scenes/, tilemaps/, prefabs/, fonts/, meshes/, rigs/}`) rather than under a `src/` level.
  - It is also why `AssetInfo` carries `registry_path` and nothing else about paths: the source root
    is `dirname(registry_path)`, and the tool has no `--source-root`.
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
  - **Registry uuids are authoring identity; manifest paths are what ships.** Godot draws the same
    line: its UIDs "only support in-editor referencing… when a game is exported, UID paths become
    invalid, meaning the only out of the box option is file paths." A reference therefore belongs on
    the registry side.
  - **Prefer ownership to reference.** An atlas owns its page, and a font its page, for the reasons
    under `AtlasLayout.zig` above. A reference is right only when two entries genuinely *share* a
    third — several materials and one normal map is the canonical case, and no asset yet is one.
  - What is missing is **validation, not expressiveness**: `validate` checks only duplicate names,
    uuids and artifact paths and each kind's own metadata. When the first reference arrives, declare it with the
    **kind-typed handles that already exist** (`TextureHandle` is `Uuid(.texture_asset)`, hooks
    included) rather than a bare `Uuid`, so validation derives the expected kind from the field's
    type instead of being told — then extend `validate` to check it resolves, is the right kind, and
    forms no cycle.
- **`Registry.deinit` and `Manifest.deinit` have no callers and stay.** Every consumer passes an
  arena, exactly as `parse` instructs, so neither is reachable — but both are correct with a gpa, and
  without them these types would be arena-only by omission rather than by design.

## The manifest

- `Manifest.zig` — `Manifest`/`Manifest.Entry`, generated from a `Registry` by `fromRegistry`
  and never hand-authored. The `shaders/<name>.spv` (its MSL beside it, `makeShaderMslPath`) / `textures/<name>.texture` / `atlases/<name>` /
  `scenes/<name>` / `tilemaps/<name>` / `prefabs/<name>` / `animators/<name>` / `fonts/<stem>.json` /
  `meshes/<stem>.json` / `collision_meshes/<stem>.json` / `sounds/<stem>.sound` / `rigs/<name>` /
  `rig_clips/<name>` scheme lives in
  `format/artifact_path.zig` (`makeArtifactPath`), beside `manifest_file_name` — **the single
  definition**, called both when writing `manifest.json` and when deciding where the build writes
  artifacts, so the two cannot drift. It sits in `format/` rather than here because the build needs
  it and cannot import this file.
  - **Only the basename counts, so two sources of one kind with one basename are refused**
    (`ArtifactPathTaken`, by `Registry.parse` and `write`): they would be one artifact, and the
    build's merged directory keeps whichever it copied last, with nothing saying so.
    `format.isSameArtifact` asks it of the scheme itself, allocating nothing, so `write` needs no
    allocator; `findSharedArtifact` names the pair for the tool's sentence.
  - `makePagePath` (a page or a buffer beside its layout) and `makeAtlasPagePath` (an atlas's baked
    page) are in the same file for the same reason, and because the
    rule it encodes — the page image sits beside its layout, named by `meta.image` — has three callers
    that must agree: the build copying the page beside the layout artifact, the build resolving the
    page's *source*, and the asset manager deriving the page from `Entry.artifact_path` at load time.
  - **`fromRegistry` takes an `artifact_root: ?[]const u8`**, and that is what lets a default
    build install `manifest.json` without the artifacts beside it: `null` leaves paths relative
    for a packaged build, a root makes them absolute into the build cache. The join lives here
    rather than in `asset_registry` so path construction stays beside `makeArtifactPath` where it is
    tested, and the tool contributes no path code of its own.
- **The manifest must never carry authoring identity**, and `test "the manifest carries nothing
  the runtime does not read"` pins the three that matter. `Entry` is `{ artifact_path, metadata }` —
  no `uuid` (that is the map key), and no `name` or `source_path`. Those are *authoring* concepts: a
  name exists so developers can write `asset_names.test_texture` instead of a uuid, and that file is
  generated from the **registry**. Neither appears in the JSON either. Don't add them without a
  runtime consumer.
- **One field does ride along that nothing at runtime reads** — `shader.MetaData.stage`, which exists
  for the compiler — because `Registry.Entry` and `Manifest.Entry` share one `MetaData` union.
  Splitting them would cost a second union, a conversion and a per-kind switch, which is the "second
  shape to drift" the single union exists to prevent, so the sharing stays.
- `entries` is an `AutoArrayHashMapUnmanaged(Handle, Entry)` keyed by the **kind-tagged**
  handle, so a hit on `.{ .texture = h }` can only be an entry whose metadata tag is `.texture` —
  the key is derived *from* that tag when the manifest is built. Wrong-kind lookups miss instead
  of needing a runtime check, which is why the asset manager has no kind-mismatch error and no index
  of its own. An array hash map, not `AutoHashMap`, because insertion order keeps `write`
  deterministic.
- Serialization: `Entry` is fully derived in both directions. Only the **container** hand-writes
  anything — the uuid-as-key — and it does so *reflectively* over `Entry`'s fields
  (`inline for` over `std.meta.fieldNames(Entry)`), so adding a field still needs no serialization
  change and there is no second shape to drift. `parse` uses `ignore_unknown_fields` so an element
  may carry the `uuid` key `Entry` lacks.
- One `manifest.json` *shape* for every install kind — there is nothing in it to strip. What
  differs is only how its paths read: absolute into the build cache for `.default`, relative for
  the packaged kinds. See `app/install.zig` in `build/CLAUDE.md` for why.
