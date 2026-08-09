# Engine Charter

This project is a small engine core with explicit rendering control, not a scene renderer.

## Goals

- Keep ownership explicit.
- Keep backend details behind `Graphics` and backend modules.
- Keep `Renderer` frame-scoped and layer-facing.
- Keep the core small enough to reason about.

## Principles

- `Application` owns the main loop and layer orchestration.
- `WindowSystem` owns platform windows, events, and surface creation.
- `Graphics` is the backend-agnostic GPU abstraction.
- `Renderer` is the per-frame API passed to layers.
- Backend modules like Vulkan own concrete resources and state tracking.
- Engine core modules should depend on interfaces, not concrete platform or backend implementations.
- Integration modules may bridge concrete window-system and graphics implementations at runtime.
- Runtime selection between supported platform/graphics pairings is acceptable at the integration boundary.
- Unsupported platform/graphics pairings should fail explicitly rather than silently doing nothing.
- It is acceptable to structure a system for future expansion while only supporting one or a few concrete cases today.
- Unsupported cases must stay explicit; do not make the API imply support that the implementation does not actually have yet.

## Scene and Subsystem Ownership

- The runtime provides services such as `Graphics.Context`, `Renderer`, windowing, events, and frame orchestration; it should not own game scene data.
- Higher-level systems such as a `SceneRenderer` should be owned by the game or layer that uses them, not by the runtime.
- Subsystems may store their own data directly in subsystem-local stores for performance rather than relying on a traditional central ECS component store.
- Game code may associate subsystem-local handles, such as a future `SceneObjectId`, with its own entity ids.
- A scene renderer should use `Graphics.Context` to create and upload GPU resources and use the frame-scoped `Renderer` to record rendering work.
- A scene renderer should not become hidden global state or a mandatory engine-wide scene graph.

## Non-Goals

- No monolithic engine framework.
- No hidden global state.
- No scene graph in the core.
- No backend-specific concepts leaking into engine-facing APIs.
- No premature abstraction for features that do not yet have at least one real user.

## Decision Rule

When unsure, put the concept in the lowest layer that can still express it cleanly.

When shaping new code, prefer a structure that can grow cleanly later, but keep current supported behavior narrow and explicit.
