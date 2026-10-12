# src/glfw/

`src/glfw/` implements the window-system side the same way `src/vulkan/` implements the GPU
side — a concrete backend behind a `core` interface. See `src/vulkan/CLAUDE.md` for that shape,
and `src/vulkan_glfw/CLAUDE.md` for the module where the two meet; neither backend imports the other.

GLFW's own rules are recorded where the vocabulary they constrain lives, not here:

- `src/core/CLAUDE.md`, under `window_system/` — why `Key` is positional while `char_input` is
  layout-resolved, and how the hand-written `Key` enum and the GLFW mapping in `glfw/Backend.zig`
  are kept in step.
- `src/core/CLAUDE.md`, under `input/` — why `Input` is a fold over the event stream rather than a
  query: the zglfw binding exposes no `getKey` or `getMouseButton`.
