# Module Boundaries

## `runtime`

- Owns the program lifecycle.
- Runs the main loop.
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


## Naming Guidance

- Use `Graphics` for backend-neutral API concepts.
- Use `Renderer` for frame-scoped engine behavior.
- Use backend names only where the concept is genuinely backend-specific.
- Use names like `*_integration` for modules that intentionally bridge concrete implementations across subsystem boundaries.
- root.zig is a file name reserved for the root of an actual build module, not just the export of a directory.
