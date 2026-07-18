# Module Boundaries

## `application`

- Owns the program lifecycle.
- Runs the main loop.
- Owns the layer stack and command queue.
- Routes events, updates, and render calls.

## `window_system`

- Owns windows and platform input/events.
- Maps windows to surfaces.
- Exposes platform-specific surface providers to graphics backends.

## `graphics`

- Owns the backend-agnostic graphics API.
- Defines render targets, render passes, formats, and frame-facing context types.
- Describes what the engine can ask the backend to do.

## `renderer`

- Owns frame-scoped rendering state.
- Provides the API layers use to record rendering work.
- Can grow into convenience APIs for scene/UI/debug renderers.
- Should not own backend resources or duplicate graphics abstractions.

## Backend modules

- Implement `Graphics.Context`.
- Own concrete GPU resources.
- Own lifetime and tracking for backend-specific images, views, and transitions.
- Translate engine abstractions into API calls.

## Integration modules

- Integration modules connect a concrete window-system implementation to a concrete graphics backend.
- They may depend on both sides directly when the engine core stays interface-only.
- They are the correct place for runtime pairing logic, such as selecting behavior based on the active graphics API.
- They should stay narrow and explicit about which pairings are actually supported.
- Examples include files such as `glfw/graphics_integration.zig`.

## Naming Guidance

- Use `Graphics` for backend-neutral API concepts.
- Use `Renderer` for frame-scoped engine behavior.
- Use backend names only where the concept is genuinely backend-specific.
- Use names like `*_integration` for modules that intentionally bridge concrete implementations across subsystem boundaries.
