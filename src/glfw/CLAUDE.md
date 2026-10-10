# src/glfw/

`src/glfw/` implements the window-system side the same way `src/vulkan/` implements the graphics
side — a concrete backend behind a `core` interface. See `src/vulkan/CLAUDE.md` for that shape,
including the `*_integration` convention for modules bridging the two.

GLFW's own rules are recorded where the vocabulary they constrain lives, not here:

- `src/core/CLAUDE.md`, under `window_system/` — why `Key` is positional while `char_input` is
  layout-resolved, and why the `Key` enum and the GLFW mapping in `glfw/Backend.zig` are both
  generated from the binding's own enum with no `else` on the switch.
- `src/core/CLAUDE.md`, under `input/` — why `Input` is a fold over the event stream rather than a
  query: the zglfw binding exposes no `getKey` or `getMouseButton`.
