# src/tools/asset_baker/

The pipeline's baker: a source file into an artifact of another shape, at build time. Fonts are the
first — a TrueType face into a distance-field page and its `asset.FontLayout`. The root `CLAUDE.md`
holds the build commands; `src/assets/CLAUDE.md` the formats it writes; `build/CLAUDE.md` the graph
that runs it.

- **Run by the build, one cached `Run` per registry entry, never typed** — as `mr_glsl` is per
  shader (`build/assets/assets.zig`, `addArtifacts`' `.font` arm). Its outputs are both of the entry's
  artifacts, so editing the face or its metadata re-bakes that font alone. Installed beside the
  editor, as the registry tool is, which passes it to a project's build (`build/CLAUDE.md`).
- **A tool of its own, not a subcommand of `asset_registry`.** This one links C (stb_truetype), which
  the registry tool has no reason to carry, and turns sources into artifacts; that one edits the
  registry and generates what is read from it. It is also where other build-time processing goes
  when it comes — baked mips, compressed textures.
- **Files by concern**: `main.zig` parses the command and writes the outputs; `font/` is fonts —
  `font.zig` bakes, `pack.zig` places glyphs on the page, `TrueType.zig` is the face through
  `truetype_shim.c`, and `sfnt.zig`/`gpos.zig` read what stb reads too little of. **A directory per
  kind it bakes, not files at its root**: the baker is to take sounds too (root `CLAUDE.md`, audio), so
  it is a module of several concerns, not one small concern as `asset_registry` is.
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
