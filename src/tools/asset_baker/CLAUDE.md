# src/tools/asset_baker/

The pipeline's baker: a source file into an artifact of another shape, at build time — an image into an
`asset.TextureImage`, its texels and mip levels ready to upload, a TrueType face into a distance-field
page and its `asset.FontLayout`, a glTF model into an `asset.MeshLayout`, its buffer and its pages, or
into an `asset.CollisionMeshLayout` and its buffer, a WAV or an Ogg Vorbis file into an
`asset.SoundClip`. The root `CLAUDE.md` holds
the build commands; `src/assets/CLAUDE.md` the formats it writes; `build/CLAUDE.md` the graph that runs
it.

- **Run by the build, one cached `Run` per registry entry, never typed** — as `mr_glsl` is per
  shader (`build/assets/assets.zig`, `addArtifacts`). A font's outputs are both of the entry's
  artifacts, so editing the face or its metadata re-bakes that font alone; an atlas is a `Run` per
  page, its layout an input, so a new layout re-bakes its pages. Installed beside the
  editor, as the registry tool is, which passes it to a project's build (`build/CLAUDE.md`).
- **A tool of its own, not a subcommand of `asset_registry`.** This one links C (stb_truetype, stb_vorbis, cgltf, MikkTSpace, meshoptimizer, bc7enc), which
  the registry tool has no reason to carry, and turns sources into artifacts; that one edits the
  registry and generates what is read from it.
- **Files by concern**: `main.zig` parses the command and writes the outputs; `texture/` is images —
  `texture.zig` bakes, `image.zig` decodes a PNG or a JPEG through zigimg, `mipmaps.zig` makes the
  levels, `bc7.zig` compresses them through `bc7_shim.cpp`; `font/` is fonts —
  `font.zig` bakes, `pack.zig` places glyphs on the page, `TrueType.zig` is the face through
  `truetype_shim.c`, and `sfnt.zig`/`gpos.zig` read what stb reads too little of; `model/` is a glTF
  model read and placed, which every bake from a model starts from — `Gltf.zig` the model through
  `gltf_shim.c`, `convert.zig` the conversion into egg-9's space, pure, and `test_model.zig` the
  hand-made models the bakes' tests build; `mesh/` bakes a mesh drawn (`mesh.zig`), and `collision_mesh/` a
  collision mesh (`collision_mesh.zig`, its tree in `tree.zig`). Not `collision_mesh/` reaching into `mesh/`:
  reading a model is neither bake's. `sound/` is sounds — `sound.zig` bakes, `wav.zig` reads a WAV,
  `Vorbis.zig` an Ogg Vorbis stream through `vorbis_shim.c`. **A directory per kind it bakes, not files
  at its root**: a module of several concerns, not one small concern as `asset_registry` is.
- **stb_truetype, behind a shim.** A plain source package pinned by commit (`build.zig.zon`'s `stb`,
  public domain), compiled with `truetype_shim.c` into a library of its own (`truetype`) that the
  baker links, so its tests can be fuzzed (root `CLAUDE.md`, Testing). The shim keeps
  `stbtt_fontinfo` on the C side and hands Zig plain values; `TrueType.zig` declares the shim's functions by hand. The ImGuizmo pattern
  (`src/imgui/gizmo/`), no translate-c. Not ImGui's copy of stb_truetype: it is compiled static inside
  ImGui, so nothing outside ImGui can call it — and a font asset must not depend on the UI library.
- **The field is stb's, analytic from the outline**: 128 on the edge, falling to 0 at
  `distance_range / 2` pixels outside and rising toward 255 as far inside, at `bake_size` pixels per
  em. A page byte read as `r8_unorm` therefore has the edge at 0.5 whatever size it is drawn at.
  Single-channel, so corners round when drawn much larger than baked; a multi-channel field is the
  answer then, and a format change.
- **stb's metrics are converted once, in `bake`**, from pixels, y down, from the pen, into the
  format's em, y up (`asset.FontLayout`, `src/assets/CLAUDE.md`).
- **Shelf packing, tallest first, deterministic** — the same face packs the same way every build. The
  page is as wide as the smallest power-of-two square that holds the glyphs and only as tall, to the
  next power of two, as the shelves reach. Its tests pin no overlap, the spacing, the page sizes and
  determinism.
- **Glyphs' edges sit 32 pixels apart, their padding included, for five mip levels** (`mip_gap`;
  `FontLayout.countMipLevels`), so text drawn a sixteenth of its bake size reads a level made for that
  size. Not one pixel apart beyond their padding: for 8 pixels of range that is three levels, a
  quarter, and text drawn smaller reads too few texels per pixel and breaks up zoomed out. The cost is
  page space: Inter's ASCII at 48 takes 1024×512 rather than 512×512. The fixture pipeline test reads
  five levels from the baked Inter.
- **Kerning is read from the `kern` feature's GPOS lookups here, not by stb.** stb reads pair
  adjustment lookups as it finds them, but not one wrapped in an Extension lookup (type 9), which is
  how large fonts reach subtables past 64 KB. Inter's letter pairs are all in one, so through stb
  alone `AV`, `To` and `LT` are unkerned — stb finds 142 pairs, all punctuation and digits — with
  nothing to say so. `gpos.zig` reads both kinds, and only the lookups the `kern` feature lists, as a
  shaper does with no other feature on, where stb reads every pair lookup whatever feature it serves;
  Inter gives 1048 pairs. stb still reads a font's legacy `kern` table, for a face with no `kern`
  feature in GPOS. Tested on a hand-built table — per-glyph pairs, class pairs inside an Extension, a
  pair under another feature left out, a table pointing past its end refused — end to end on
  Inter (`tests/assets/pipeline.zig`'s `AV`), and fuzzed from the hand-built table: a font is the
  user's, so any table is kerned or refused, never read past or overflowed.
- **A codepoint of the charset the face lacks is left out**, and whoever lays out text finds it
  missing and falls back.

## Meshes

- **meshoptimizer orders every mesh for the GPU** (`mesh/mesh.zig`'s `orderForGpu`): each submesh's
  triangles so a vertex just transformed is used again while the GPU has it, then so nearer ones tend
  to come first — giving up to 5% of the cache's hits for it — and the vertices as the indices first use
  them, those none uses dropped. A plain source package pinned by tag (`meshoptimizer`, MIT), compiled
  whole into a library of its own (`meshopt`, C++ without exceptions), its plain C interface declared
  by hand in `mesh/meshopt.zig` with **no shim**: nothing of its crosses but pointers, counts and
  floats. It is the one simplifier and clusterizer every engine of note uses, and what a mesh's levels
  of detail are made with.
- **Each submesh gets simpler levels of detail** (`mesh.zig`'s `addLevels`, `asset.MeshLayout.Level`),
  up to the registry's `max_simplified_levels`: each simplified by meshoptimizer **from the full
  surface** to half the triangles of the one before, so each level's deviation is from the full
  surface — what a renderer measures — kept no smaller than the finer level's, as the format holds;
  texture coordinates and normals weighed beside the position, so seams and creases go late; **its
  open edges locked**, so a submesh meeting another at a seam never cracks from it whatever level either
  is drawn at; ordered for the vertex cache; appended after every full surface, over the same vertices.
  It stops at a level keeping more than four fifths of the one before. The deviation counts the
  attributes' error with the position's, which can only make a renderer choose a finer level than it
  needs, never a coarser one.
- **A submesh of 8192 triangles or more is cut into a hierarchy of clusters too** (`mesh.zig`'s
  `addClusters`, `asset.MeshLayout.Cluster`), unless its registry entry says `clusters: false`: by
  meshoptimizer's own cluster builder, `demo/clusterlod.h` — Nanite's scheme, clusters of 128
  triangles partitioned into groups, each group's boundary locked and its inside simplified to half,
  then cut into clusters again — at its defaults for rasterization, simplifying permissively but keeping
  every edge where a texture coordinate or a normal differs either side. **Compiled once in a file of
  ours** (`mesh/clusterlod.cpp`) into the `meshopt` library: the header is the implementation, C++
  with a plain C interface, and the file also reports each struct's size, which a test holds
  `meshopt.zig`'s declarations to — a field declared out of step would read every one after it wrong.
  Not a builder of our own: the partitioning, the locking and the error's merging across levels are
  where a hierarchy cracks, and this one is the reference for them. Each cluster's vertices are listed
  in the order its triangles first use them, its triangles made places among them; the builder holds a
  cluster to `cluster_max_vertices`. **Smaller submeshes have none**: a
  handful of clusters, where a pass choosing among them costs more than they save. The test is a cut
  at every deviation the clusters carry on a closed sphere of 32,768 triangles: each cut draws every
  edge exactly twice — no crack, no overlap — the finest the full surface, a coarser one never more —
  and each cluster lists every vertex its triangles use, once.
- **cgltf and MikkTSpace, behind one shim.** Plain source packages pinned by commit (`build.zig.zon`'s
  `cgltf`, MIT, and `mikktspace`, zlib), compiled with `model/gltf_shim.c` into a library of their own
  (`gltf`), as stb is. The shim keeps `cgltf_data` on its side and fills structs of its own that
  `Gltf.zig` declares again; no struct of cgltf's crosses. cgltf rather than a reader of our own: glTF's
  accessors — strides, sparse values, normalized integers, the `.glb` container — are a format's worth
  of rules, and cgltf is small, fuzzed upstream and checks a model against its buffers (`cgltf_validate`),
  index bounds included.
- **What cgltf keeps is copied into memory of its own** — the model and each buffer file. It reads a
  buffer's values in place, as aligned as `malloc` makes them: a `.glb`'s binary chunk read where the
  caller's bytes happen to sit traps under C's sanitizer. `"a glb's own buffer is read … wherever its
  bytes sit in memory"` hands it bytes one past an alignment.
- **And a model's accessors must be aligned as glTF says before cgltf reads them** — each offset into
  its buffer and its view's stride a multiple of its component's size, sparse parts too
  (`egg9_accessors_aligned`). cgltf reads values in place as their type, `cgltf_validate`'s index bound
  among them, and checks none of it: an index two bytes past a multiple of four is undefined behavior
  in C. A misaligned model is refused as invalid, before `cgltf_validate`.
- **Files a model names are read through Zig** (`Gltf.Files`, which the shim calls back), named as the
  build names them (`asset.gltf.decodeUri`, `isFileBeside`), so what the build tracks as an input and
  what the baker opens are the same file. A name reaching out of the model's directory is refused.
- **The conversion is a relabeling plus the node's placement** (`convert.zig`'s file comment): z
  negated, so a triangle's winding is kept and a tangent's `w` negated; a mirrored node reverses its
  winding, as glTF says. Its invariant — written component-wise, `cross(b - a, c - a)` against the
  normal, and `cross(normal, tangent) * w` along the image's up — is checked on every bake test
  (`convert.testing`), for a plain quad, a turned and stretched node, a mirrored one, tangents from the
  file and from MikkTSpace.
- **Tangents are glTF's: `cross(normal, tangent) * w` where the normal texture's green points**, up the
  image. MikkTSpace's sign puts it along +v, down the image, so its `w` is negated. A primitive with no
  normals is flat — a normal per triangle — and its tangents ignored, as glTF says; with no tangents
  and a normal texture, MikkTSpace makes them on the unwelded triangles, which the weld joins again.
- **MikkTSpace checks nothing it divides by**: it places corners in a grid by their extent on one axis,
  converting the quotient to an int, so a value that is not finite, positions further apart than a
  float holds, or corners all at one point are undefined behavior in C. The bake refuses the first two
  for every primitive (`error.ModelValuesInvalid`); `Gltf.generateTangents` gives no tangents for the
  third. Each has a unit test.
- **MikkTSpace is compiled with one line fixed** (`build/internal/modules.zig`'s `patchSource`, with
  `mikktspace_fixes`): its quicksorts rotate their seed by `seed >> (32 - t)`, a shift by 32 when `t`
  is 0 — undefined in C, and a trap under the sanitizer on a mesh whose seed reaches it, which a
  cube's does and the fuzz test's quad's does not. Masked to `(32 - t) & 31`, the shift x86 and arm64
  make of it anyway, from the pinned source read at configure time; the build fails if the line is not
  there twice. Not a vendored copy, which would leave the pin and its provenance behind; not the
  sanitizer turned off for the file, which would leave the behavior undefined. `"a normal-mapped cube
  with no tangents gets MikkTSpace's"` traps without it.
- **Welded by the bits**: a vertex equal to one already in the mesh, every float to the bit, is that
  one, in the order first named — so a bake is deterministic, and an unwelded primitive goes back to
  its shared corners.
- **Images are baked as textures, a page per image and color space**, read by role — the base color and
  emissive sRGB, the data maps linear — one image read both ways two pages; mipped unless its sampler's
  minification filter is plain nearest or linear, as glTF says a texture without mipmaps is. `mesh.zig`
  reads only their signatures, so a model's bake and its fuzzing decode nothing; `main.zig` bakes each
  page it names (`texture.bake`).
- **Refused by name, never baked wrong**: a primitive not of triangles, a blended material, any
  required extension, an image that is no PNG or JPEG, a textured primitive with no texture coordinates
  or a texture reading a second set, a value that is not finite, more than a `u32` counts — checked
  before anything is read, since an accessor with no buffer view costs the file nothing.
- **Fuzzed from a hand-made model** — textured, normal-mapped, under a mirrored child — whatever it
  becomes either refused or a mesh the format accepts, buffer included. The fuzzer chooses its values
  first, as the tilemap's chooses a map's: buffer floats of any bits, factors and scales past what a
  float holds, which JSON can say; then edits a few bytes, for the structure values cannot reach. Byte
  edits alone seldom write a number that large over the right four bytes.

## Collision meshes

- **The model's shape alone, from the same reading as a drawn mesh's** (`collision_mesh/collision_mesh.zig`): every
  triangle the default scene shows, placed by its node through `convert.Placement` — the same z mirror,
  a mirrored node's winding reversed — so a collision mesh baked from a model lies exactly under the mesh
  drawn from it. Materials, normals and texture coordinates are not read. Refused by name as the drawn
  mesh's bake refuses: not triangles, a required extension, a value not finite or spanning more than a
  float holds, more than a `u32` counts, nothing with an area.
- **Welded by position**, `-0` as `0`: corners a drawn mesh keeps apart for a seam or a hard edge are one
  here, so two triangles meeting along an edge share its indices and the edge can be judged. A triangle
  of no area — its area against its longest edge's square below a millionth, measured in `f64` — and one
  named twice, either way round, are left out: a face drawn on both sides collides as one.
- **An edge is real when its fold is** (`markEdges`): it bounds one triangle, more than two meet along
  it, its two triangles are wound against each other so neither says which side is out, or they fold
  away from each other — convex — by more than 5° (`edge_cos`). A flat floor's diagonal, a concave
  corner and a gentle rise are not. Jolt's rule, with its angle: below it a floor modeled with small
  rises slides as a floor, above it a step's lip is a lip.
- **The tree is binned by the surface area heuristic** (`collision_mesh/tree.zig`): sixteen planes on each
  axis across the triangles' centers, the one whose sides' areas weighted by their counts are least;
  leaves of at most four. Areas are compared in `f64`, which holds the product of any two `f32`
  extents. **A node is halved by its centers once the levels left are only what halving needs** to
  reach leaves of four (`countLevels`), so however the triangles lie the tree is no deeper than the
  format's `max_depth`. Ties go by order, so the same model bakes to the same bytes.
- **Fuzzed from the test model** as the mesh bake is: any model either refused or baked to a layout and a
  buffer the format accepts.

## Textures

- **An image is decoded and its mip levels made here, once, at build time** (`texture/`), never by the
  runtime: the decode and the filter are the work a load would repeat every run — seconds in a debug
  build for a large atlas — and a build's tool runs `ReleaseSafe` whatever the app's mode. What
  comes out is `asset.TextureImage`, the bytes the loader uploads (`src/assets/CLAUDE.md`).
- **zigimg decodes**, PNG and JPEG — progressive JPEG with subsampled color among them, tested on a
  fixture — and an eight-bit image is copied as its bytes, expanded to RGBA or cut to red, rather than
  read through float colors (`image.copyTexels`); any other layout goes through zigimg's float
  iterator. It is the baker's alone: no runtime module imports it, and it is a lazy package the root
  build fetches with the tools' (`build/CLAUDE.md`).
- **Each texel is its four parents averaged, color weighted by alpha** (`mipmaps.zig`), so a
  transparent texel's color does not darken an edge, **and sRGB art averaged as light** — averaging
  encoded bytes comes out too dark: black and sRGB 188 average to 137, not 94. Through two tables,
  not a `pow` per channel: each byte's light, and the 255 lights halfway between bytes, searched — the
  byte nearest a light exactly as rounding the curve gives it, but where the curve's own float error
  puts a light on a half step. A distance page is plain averages, one byte a texel.
- **How deep is the asset's**: a texture's every level unless its metadata says `mipmaps: false`; an
  atlas's page and normal map only as deep as half the smallest gap between its frames
  (`--atlas`, `asset.AtlasLayout.countMipLevels`) — at a deeper level, a sprite's edge texel and the
  filter's neighbor of it cover its neighbor's pixels — assuming each frame's padding is its own
  extrusion, split evenly, as packers write it; a font page as deep as its glyphs' padding allows,
  always, since text is drawn at every size.
- **Color is compressed to BC7 after its levels are made** (`bc7.zig`), unless its metadata says
  `compression: none` — each level from the one made at full precision, since a compressed level
  cannot be filtered. A quarter of the bytes: a 4096×3140 atlas page and its levels are 16 MB, not
  64. **bc7enc** (`bc7enc_rdo`, MIT or public domain, a plain source package pinned by commit) does it,
  compiled with `bc7_shim.cpp` into a library of its own (`bc7`), as stb is; the shim hands Zig a
  block in and sixteen bytes out, and decodes one for the tests.
  - **At its uber level 1**, perceptual weights for sRGB art and even ones for linear: on a large
    atlas within a tenth of a decibel of its slowest level, in half the time — a second for that page.
    Not a level the registry chooses: nothing has needed another.
  - **Every block row of every level is a job**, taken by as many threads as the machine has, each
    block's bytes the same whichever thread encodes it, so a bake is deterministic.
  - **A partial block repeats its last row and column**, which keeps the edge's colors in the block's
    endpoints; what lies past the level's edge is never sampled.
  - **A font's page stays a byte a texel**: BC4 would halve it, but its three-bit steps move a
    distance's edge, which is what keeps text sharp, for a page of half a megabyte. **A mesh's pages
    are always BC7**, a model's images having no metadata of their own.

## Sounds

- **A sound is baked to 16 bits at its source's own rate** (`sound/sound.zig`): the mixer resamples
  every voice to its own rate as it plays, which pitch needs anyway, so a bake at the mixer's rate
  would be a second resampling. The source is told by its first bytes, `RIFF` or `OggS`, not its
  name. **Refused by name before anything is decoded**: no channel or more than two
  (`SoundChannelsUnsupported`) and a rate outside the mixer's 8 to 192 kHz (`SoundRateOutOfRange`) —
  what `asset.SoundClip` and the mixer refuse, so the build fails rather than whatever makes a sound
  of it — and, decoded, no frame (`SoundEmpty`). Not a downmix of more channels: which of them a game
  wants is the art's to say, in the file it exports.
- **Ogg Vorbis through stb_vorbis, behind a shim** (`sound/vorbis_shim.c`, `Vorbis.zig`): the same
  pinned `stb` package as stb_truetype, compiled with its shim into a library of its own (`vorbis`),
  for the same reason — no C in a fuzzed module. From memory only: stdio and the push API are compiled
  out. Not ExtAudioFile or another platform decoder: the baker is a host tool on every platform, and
  a bake must be the same bytes on each. Not libvorbis: one file of C, public domain, already pinned.
- **stb_vorbis is compiled with what a corrupt stream breaks fixed** (`build/internal/modules.zig`'s
  `patchSource`, with `stb_vorbis_fixes`), as MikkTSpace is, the patched file in a directory of its own
  that the shim's `#include` finds. stb checks a stream's structure but not the arithmetic on what it
  reads, and reports every failed allocation as out of memory: unpatched, a corrupt stream traps the
  baker under the sanitizer, or is refused as out of memory. Fixed: a packet's end, read as -1,
  shifted only unsigned; the comment header's lengths refused when negative or past the stream, and
  the last comment when it runs past its packet; the comment list zeroed, so a header refused partway
  frees only what it read, and not walked when it could not be allocated; a codebook's lookup values
  compared as the floating-point power they are, and their product checked before it overflows; a
  31-bit codeword's mask made unsigned; a sample far out of range converted to 16 bits by unsigned
  arithmetic.
  - **A table of no bytes, or of more than an int addresses, is the stream's fault**: stb passes a
    size as an int, so one that overflowed reaches its allocation truncated, and it reports both as
    out of memory. The patched allocation refuses them and marks the stream, and its error turns out
    of memory into a corrupt setup for a stream so marked — so `error.OutOfMemory` from `Vorbis.open`
    is a `malloc` that failed, never what the bytes say. Not each allocation's caller patched: there
    are thirty.
  - **Fuzzed from the fixture** (`tests/assets/sounds/tone.ogg`): any edit or cut of it is refused by
    name or decoded to the frames its last page counts — a trap in the C, or out of memory, fails it.
    Each fix has a unit test, a hand-made edit of the fixture that fails without it — a trap, out of
    memory, or a corrupt stream opened — but for three no edit reaches deterministically: the
    comment list's zeroing, which matters only where `malloc` hands back memory not zeroed, its
    walk, which only a failed allocation reaches, and the lookup values' product, which no stream
    the fuzzing made reached.
- **A stream is whole only when it decodes to the frames its last page counts.** stb stops at a
  stream cut short with no fault of its own, decoding the packets that are whole; and one cut inside
  a page has no last page stb can find. Either is refused (`VorbisStreamInvalid`), as is a fault stb
  reports, rather than baked short. A stream cut exactly between pages reads as a shorter stream:
  nothing in it says otherwise.
- **A WAV is read in pure Zig** (`sound/wav.zig`): RIFF's chunks walked within the size its header
  gives — a tag appended after it is not read — for the first `fmt ` and the first `data`, any other
  chunk passed over with its pad byte. PCM of 8, 16, 24 and 32 bits and 32-bit float, plain or in
  `WAVE_FORMAT_EXTENSIBLE`'s wrapping, whose sub-format must be a classic tag's GUID; anything else is
  refused by name (`WavEncodingUnsupported`), as are a chunk past the end, a missing chunk, a block
  that is not its channels' samples and data that is not whole frames. Not a C library: the format is
  a page of rules, and a reader of our own is fuzzed whole.
- **Converted to 16 bits by truncation, not dither**: a wider integer keeps its top 16 bits, 8-bit
  samples are shifted up to them, a float is clamped to ±1, scaled by 32767 and rounded, and not a
  number is silence — so a bake is the same bytes every time.
- **Fuzzed from a hand-made extensible 24-bit WAV** with a chunk to pass over before its data: any edit
  of it is refused by name or read to frames exactly its data chunk's, inside the file, every sample
  decoded.
