# src/metal_glfw/

Module `metal_glfw_integration`: Metal presenting through GLFW, as `src/vulkan_glfw/` is Vulkan's — the
one place the two meet, so neither imports the other. Made for a macOS target alone, on darwin-zig's
bindings (`src/metal/CLAUDE.md`).

- **A window's surface is a `CAMetalLayer` made the layer of its view** (`attachLayer`), which the
  Metal backend adopts (`Backend.adoptSurface`): the layer is handed over set before `wantsLayer`, so
  the view hosts it rather than making a layer of its own. Its drawable size is the backend's, set
  from the window's framebuffer size and followed on each resize; its scale is the window's backing
  scale, read when it is made.
- **It knows nothing of the backend**: what it makes is the framework's layer, so it imports darwin-zig
  and GLFW alone, and the runtime's Metal part hands the layer to the backend
  (`src/runtime/platform/gpu/metal.zig`).
- Nothing here has unit tests: it needs a window, which only the smoke tests have.
