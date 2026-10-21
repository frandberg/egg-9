# src/tools/asset_baker/

The pipeline's baker: a source file into an artifact of another shape, at build time. Fonts are the
first — a TrueType face into a distance-field page and its `asset.FontLayout`. The root `CLAUDE.md`
holds the build commands; `src/assets/CLAUDE.md` the formats it writes; `build/CLAUDE.md` the graph
that runs it.

- **Run by the build, one cached `Run` per registry entry, never typed** — as `mr_glsl` is per
  shader (`build/assets/assets.zig`, `addArtifacts`' `.font` arm). Its outputs are both of the entry's
  artifacts, so editing the face or its metadata re-bakes that font alone. Host-targeted and
  installed, as the registry tool is, so `assets.Tools.get(dep)` finds it.
- **A tool of its own, not a subcommand of `asset_registry`** — decided with the user, who renamed
  that one for the registry when this arrived. This one links C (stb_truetype) and turns sources into
  artifacts; that one edits the registry and generates what is read from it. It is also where other
  build-time processing goes when it comes — baked mips, compressed textures.
- **Files by concern**: `main.zig` parses the command and writes the outputs; `font/` is fonts —
  `font.zig` bakes, `pack.zig` places glyphs on the page, `TrueType.zig` is the face through
  `truetype_shim.c`, and `sfnt.zig`/`gpos.zig` read what stb reads too little of. **A directory per
  kind it bakes, not files at its root**: the baker is to take sounds too (root `CLAUDE.md`, audio), so
  it is a module of several concerns, not one small concern as `asset_registry` is. The font files sat
  at its root until a cleanup, when the second kind was already planned.
- **stb_truetype, behind a shim.** A plain source package pinned by commit (`build.zig.zon`'s `stb`,
  public domain), compiled with `truetype_shim.c`, which keeps `stbtt_fontinfo` on the C side and
  hands Zig plain values; `TrueType.zig` declares the shim's functions by hand. The ImGuizmo pattern
  (`src/imgui/gizmo/`), no translate-c. ImGui carries a copy of stb_truetype too, compiled static
  inside it, so nothing outside ImGui can call it — and a font asset must not depend on the UI library.
- **The field is stb's, analytic from the outline**: 128 on the edge, falling to 0 at
  `distance_range / 2` pixels outside and rising toward 255 as far inside, at `bake_size` pixels per
  em. A page byte read as `r8_unorm` therefore has the edge at 0.5 whatever size it is drawn at.
  Single-channel, so corners round when drawn much larger than baked; a multi-channel field is the
  answer then, and a format change.
- **stb's metrics are converted once, in `bake`**, from pixels, y down, from the pen, into the
  format's em, y up (`asset.FontLayout`, `src/assets/CLAUDE.md`).
- **Shelf packing, tallest first, deterministic** — the same face packs the same way every build. The
  page is as wide as the smallest power-of-two square that holds the glyphs and only as tall, to the
  next power of two, as the shelves reach. Tested: no overlap, spacing kept, sizes, determinism, each
  inverted.
- **Glyphs' edges sit 32 pixels apart, their padding included, for five mip levels** (`mip_gap`;
  `FontLayout.countMipLevels`), so text drawn a sixteenth of its bake size reads a level made for that
  size. They sat one pixel apart beyond their padding, which for 8 pixels of range was three levels,
  a quarter; text drawn smaller read too few texels per pixel, and broke up zoomed out. The cost is
  page space: Inter's ASCII at 48 went from 512×512 to 1024×512. The fixture pipeline test reads five
  levels from the baked Inter, and fails with the old spacing.
- **Kerning is read from the `kern` feature's GPOS lookups here, not by stb — found by the fixture
  test.** stb reads pair adjustment lookups as it finds them, but not one wrapped in an Extension
  lookup (type 9), which is how large fonts reach subtables past 64 KB. Inter's letter pairs are all
  in one, so through stb alone `AV`, `To` and `LT` were unkerned — 142 pairs, all punctuation and
  digits — with nothing to say so. `gpos.zig` reads both kinds, and only the lookups the `kern` feature
  lists, as a shaper does with no other feature on; stb read every pair lookup whatever feature it
  served. Inter now gives 1048 pairs. stb still reads a font's legacy `kern` table, for a face with no
  `kern` feature in GPOS. Tested on a hand-built table — per-glyph pairs, class pairs inside an
  Extension, a pair under another feature left out, a table pointing past its end refused — each
  inverted, and end to end on Inter (`tests/assets/pipeline.zig`'s `AV`).
- **A codepoint of the charset the face lacks is left out**, and whoever lays out text finds it
  missing and falls back.
