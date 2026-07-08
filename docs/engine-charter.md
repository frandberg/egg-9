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
- Prefer the simplest abstraction that fits the current need.
- It is acceptable to structure a system for future expansion while only supporting one or a few concrete cases today.
- Unsupported cases must stay explicit; do not make the API imply support that the implementation does not actually have yet.

## Non-Goals

- No monolithic engine framework.
- No hidden global state.
- No scene graph in the core.
- No backend-specific concepts leaking into engine-facing APIs.
- No premature abstraction for features that do not yet have at least one real user.

## Decision Rule

When unsure, put the concept in the lowest layer that can still express it cleanly.

When shaping new code, prefer a structure that can grow cleanly later, but keep current supported behavior narrow and explicit.
