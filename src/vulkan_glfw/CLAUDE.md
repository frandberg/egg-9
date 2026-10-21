# src/vulkan_glfw/

Module `vulkan_glfw_integration`: Vulkan presenting through GLFW — the one place the two concrete
backends meet. The root `CLAUDE.md` holds the layering diagram; `src/vulkan/CLAUDE.md` and
`src/core/CLAUDE.md` hold each side's rules.

- **A module of its own, so neither backend imports the other.** `vulkan_api` takes what presenting
  needs as data — `vulkan.Wsi`, the instance extensions plus a presentation-support query — and adopts
  a `vk.SurfaceKHR` it is handed (`Backend.adoptSurface`). This module builds both from GLFW, and the
  runtime, which holds one backend of each kind, calls it (`src/runtime/platform/integration.zig`).
  Not a file inside the Vulkan backend, because then `vulkan_api` would import zglfw: every device test
  would link GLFW for a library it never calls, and the backend's signatures would name the window
  system. A second window system or GPU backend is a second module of this shape, not a branch inside
  either backend.
- **`initLoader` runs before GLFW starts.** GLFW reads the Vulkan loader as an *init* hint: handed
  over after `glfw.init`, it is silently ignored and GLFW opens `libvulkan` by name itself — which a
  macOS dist bundle, carrying only MoltenVK, does not contain. The order is library → hint → window
  system → GPU backend (`src/runtime/CLAUDE.md`).
- **`wsi()` returns GLFW's failure as an error**, not a panic: the backend's `init` already reports
  errors through that path.
- Nothing here has unit tests: every function is one GLFW call needing a window system, which only the
  platformer smoke test has.
