# src/vulkan_glfw/

Module `vulkan_glfw_integration`: Vulkan presenting through GLFW — the one place the two concrete
backends meet. The root `CLAUDE.md` holds the layering diagram; `src/vulkan/CLAUDE.md` and
`src/core/CLAUDE.md` hold each side's rules.

- **A module of its own, so neither backend imports the other.** It was
  `vulkan/window_system_integration.zig`, inside the Vulkan backend, which made `vulkan_api` import
  zglfw: every device test linked GLFW for a library it never called, and the Vulkan backend's
  signatures named the window system (`?config.WindowSystemApi`, `createSurfaceForGlfwWindow`). Now
  `vulkan_api` takes what presenting needs as data — `vulkan.Wsi`, the instance extensions plus a
  presentation-support query — and adopts a `vk.SurfaceKHR` it is handed (`Backend.adoptSurface`).
  This module builds both from GLFW, and the runtime, which holds one backend of each kind, calls it
  (`src/runtime/platform/integration.zig`). A second window system or GPU backend is a second module
  of this shape, not a branch inside either backend.
- **`initLoader` runs before GLFW starts.** GLFW reads the Vulkan loader as an *init* hint: handed
  over after `glfw.init`, it is silently ignored and GLFW opens `libvulkan` by name itself — which a
  macOS dist bundle, carrying only MoltenVK, does not contain. The runtime used to start the window
  system first and hand the loader over after (`Loader.init` called the hint), so every build ran on
  GLFW's own library search; the order is now library → hint → window system → GPU backend
  (`src/runtime/CLAUDE.md`). A dist bundle was launched with `VULKAN_SDK` unset and presented.
- **`wsi()` returns GLFW's failure as an error.** The old `requiredInstanceExtensions` `@panic`ked,
  in a path the backend's `init` already reports errors through.
- Nothing here has unit tests: every function is one GLFW call needing a window system, which only the
  platformer smoke test has.
