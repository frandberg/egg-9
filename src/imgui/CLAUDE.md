# src/imgui/

`imgui_integration`: Dear ImGui on the engine's interfaces. An `*_integration` module in the naming
rule's sense — it bridges ImGui and the engine and belongs to neither. Built on `core`, `egg-9`,
`math` and `utils` only, so it runs on any backend the engine runs on. The editor (`editor/`) is its
first user; any app may import it.

- **No stock backends.** `imgui_impl_glfw` installs its own callbacks on the native window, which
  would fight the engine's and tie the UI to GLFW; `imgui_impl_vulkan` wants the raw device, queue
  and descriptor pool, which `core` does not hand out. `Platform` translates engine events and
  window-system queries instead, and `Renderer` draws on `Gpu.Context`. Every window-system
  capability ImGui needed and the engine lacked — framebuffer vs window size, content scale, cursor
  shapes, the clipboard — was added to `WindowSystem.Context` as a general feature, not here.
- **`Gui` is the app-facing type**: context + platform + renderer, heap-allocated because `Platform`
  gives ImGui its own address as clipboard user data. One per process — ImGui's current context is a
  global, and `create` refuses a second rather than letting two share it silently.
- **Draw it after the scene, onto the same surface.** `WindowView.present` then `Gui.render`: the
  runtime submits command buffers in the order they were vended, so the UI lands on top. The render
  pass loads rather than clears.
- **Vertices and indices are pulled through a GPU address**, as `BatchRenderer`'s quads are: one
  dynamic storage buffer per frame holds both, and `imgui.vert` reads them as 32-bit words —
  `ImDrawVert` is 20 bytes (not an std430 stride) and `ImDrawIdx` is 16-bit, and unpacking words
  avoids requiring scalar-block-layout and 16-bit-storage features for two shifts and a mask.
  `RendererHasVtxOffset` is set: the per-command `VtxOffset` is pushed as `vertex_base`.
- **Textures follow ImGui 1.92's protocol** (`RendererHasTextures`). An `ImTextureID` is a bindless
  slot plus one, so zero stays `ImTextureID_Invalid`. `Gui.textureId` registers an engine texture for
  `igImage`.
  - **`WantUpdates` recreates the texture into a fresh slot rather than patching it.** ImGui only
    writes never-sampled regions, so a sub-rect copy would be safe in principle — but the engine's
    uploads run on the transfer queue while in-flight frames sample the image on the graphics queue,
    and the image cannot change layout for the copy without racing them. A new texture races
    nothing, and destroying the old one waits for the device; updates are rare (a new glyph size), so
    that is affordable. A frame-ordered region upload is the change if they stop being rare.
  - Creation waits for the upload (`Gpu.Context.waitForUploads`): ImGui samples a texture the frame
    it is acknowledged and makes no residency check of its own.
  - A slot is reused only after its texture's `destroyTexture`, which waits for the device, so no
    in-flight frame can still read it. Registered engine textures keep their slot for the
    renderer's life, as `BatchRenderer`'s do — releasing one safely is eviction's problem.
- **Colours are decoded on an sRGB output.** ImGui's colours are display values. On an sRGB target
  the hardware encodes on write, so `imgui.vert` decodes first (`Format.Color.isSrgb` decides once at
  `init`, as for `FullscreenPass`), or every colour washes out. Blending then happens in the output's
  space, which means an sRGB and a unorm output produce *different* overlaps by design — so the golden
  test keeps a reference per output encoding, and its probes derive both.
- **`inspector.zig` edits any plain-data value by reflection**: the scene serializer's type walk,
  aimed at widgets. Same vocabulary — `BoundedString` and `Uuid` by type identity, tagged unions only,
  pointers rejected at compile time. `defaultValue` exists because `std.mem.zeroes` refuses a tagged
  union, which is exactly what turning on an optional collider produces.
- **The C API is translated, then fixed up.** cimgui is generated "with imgui_internal.h api", and
  translate-c demotes about fifteen internal structs to opaque (bitfields) *after* pointers to them
  were emitted as `[*c]T`, which Zig rejects — so the module would not compile over types nothing
  reads. `src/tools/opaque_pointer_fixup` rewrites those to `?*T`, the form translate-c emits when it
  knows up front; see `build/CLAUDE.md`.
- **Tests**: `zig build test` covers the device-free parts (key and cursor mapping, clip-rect
  conversion, texture ids, inspector type recognition). `zig build test-golden` renders a fixed frame
  — fills, an alpha overlap, a clip, text — through both output encodings and at depth 3 with a decoy,
  against probes and `tests/rendering/references/imgui_{srgb,unorm}.png`. Inverted: skipping the
  decode, skipping the scissor, and slot-0 buffer addresses each fail it.
