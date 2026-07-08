# Current Priorities

## Immediate

- Finish the frame lifecycle cleanly.
- Keep presentation and attachment tracking correct.
- Keep the main thread path simple and reliable.
- Remove stale scaffolding after refactors.

## Verification

- For code that affects engine runtime behavior, prefer both `zig build` and `zig build sandbox`.
- Treat `zig build sandbox` as the default smoke test for startup, frame loop, presentation, and clean shutdown.
- Use the sandbox signal-based shutdown path to end runtime verification cleanly.

## Near Term

- Stabilize the renderer as the layer-facing render API.
- Add update/timestep flow to the application loop.
- Add resize handling and swapchain recreation when needed.
- Introduce real rendering resources only when the engine needs them.
- Keep the code structured so features can expand later without pretending unsupported cases already work.

## Later

- Add offscreen targets.
- Add buffers, textures, shaders, and pipelines.
- Add a first real higher-level renderer, such as scene or UI rendering.

## Avoid For Now

- Scene graph complexity in the core.
- Premature cross-backend abstractions.
- Duplicate resource types in multiple layers.
