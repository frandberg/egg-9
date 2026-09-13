# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

egg-9 is a small Zig game/graphics engine with a Vulkan backend and GLFW windowing, built around
explicit rendering control rather than a scene-graph engine. `sandbox/` is the sample app used to
exercise engine features. Zig `0.16.0` is required (see `build.zig.zon`).

## Build & run

- `zig build` — build everything (engine modules, asset manifest tool, sandbox app).
- `zig build sandbox` — build and run the sandbox app.
- `zig build asset-manifest -- <folder> <output>` — run the asset manifest generator tool directly.
- `zig build -Ddist` — build the sandbox for portable/dist installation (bundles MoltenVK on macOS
  instead of linking against a local Vulkan SDK install).
- `zig build --fetch` — fetch all `build.zig.zon` dependencies (needed once for offline builds).

There is no separate lint or test-runner command configured in `build.zig` currently; correctness is
verified by building and smoke-testing the sandbox (see below).

### Verifying changes (from `docs/current-priorities.md`)

- For changes that affect engine runtime behavior, prefer `zig build` plus a short sandbox smoke test
  over trusting the build alone.
- Run the *installed* binary directly so an interrupt signal targets the actual process, not the
  build runner:
  ```sh
  zig build install && ./zig-out/bin/Sandbox & pid=$!; sleep 3; kill -INT "$pid"; wait "$pid"
  ```
- Do not rely on interrupting `zig build sandbox` — that can signal the build runner instead of the
  spawned app and leave the window open.
- Never run the sandbox without sending an interrupt within a few seconds.
- If a build fails, confirm the failure is caused by your own changes before fixing it. If unrelated
  errors are blocking the build, ask before refactoring other parts of the code to make it pass.

## Architecture

The codebase is layered strictly bottom-up; each layer only depends on the ones below it, and higher
layers depend on interfaces, not concrete backend types.

```
math, utils                     leaf modules — no engine dependencies
  └─ core                       backend-agnostic interfaces (src/core/)
       └─ engine ("egg-9")      asset/camera/batch_renderer/world, built on core interfaces
            └─ sandbox          sample Application implementing the core.Application interface

glfw_api, vulkan_api            concrete backend implementations of core interfaces
       └─ runtime                glues backends + core + an Application into one executable
```

- **`src/core/`** — the engine's public, backend-agnostic contract. Key pieces:
  - `application/` — the `Application(caps)` interface (create/destroy/update/on_event/on_render
    function pointers) and `PlatformCapabilities`, a comptime struct of feature flags
    (`graphics`, `window_system`, `renderer`, `present`). Capabilities gate which struct fields and
    methods exist at compile time — calling a service that isn't enabled is a `@compileError`, not a
    runtime failure. `application/reflect.zig` adapts a concrete `Application.zig`-style struct
    (with `onInit`/`onUpdate`/etc. methods) into the function-pointer `Application(caps)` interface.
  - `graphics/` — `Graphics.Context` (the backend-agnostic GPU abstraction: buffers, textures,
    pipelines, samplers, shader data, render targets/passes).
  - `renderer/` — `Renderer`, the frame-scoped API passed to `on_render`. Records rendering work;
    does not own backend resources.
  - `window_system/` — `WindowSystem.Context`, windows/events/surface creation, backend-agnostic.
  - `presentation/` — `Presentation`, ties a window to a swapchain/surface for presenting frames.
- **`src/engine/`** (module name `egg-9`) — higher-level engine features built purely on `core`
  interfaces: `asset/` (manifest-driven asset loading — see `src/tools/asset_manifest/`), `camera/`,
  `batch_renderer/` (`BatchRenderer`), and `world/` (`TransformStore`). The engine re-exports `core`'s
  interfaces alongside its own.
- **`src/vulkan/`** and **`src/glfw/`** — concrete backend implementations. `vulkan/backend.zig`
  exposes `Backend(config: Graphics.Config)`, which implements `core.Graphics.Context` and owns real
  GPU resources; `vulkan/Resources/` owns lifetime/tracking for buffers, images, pipelines,
  swapchains, etc. `vulkan/Loader.zig` dlopens `libvulkan`/MoltenVK and resolves
  `vkGetInstanceProcAddr` at *runtime* (constructed via `graphics_backend.Bootstrap.init` in
  `src/runtime/Platform/graphics_backend.zig`) — this used to be a build-time concern
  (`build/vulkan_loader.zig`, now deleted); Vulkan library loading moved to the runtime as part of the
  runtime taking over process startup. `glfw/` implements the window-system side the same way. Modules named
  `*_integration` (e.g. `vulkan/window_system_integration.zig`) intentionally bridge two concrete
  backends (e.g. Vulkan WSI ↔ GLFW) across what would otherwise be a subsystem boundary.
- **`src/runtime/`** — the executable's entry point and main loop.
  - `main.zig` is the actual `pub fn main`; it builds `Runtime(app_desc.capabilities)` from the
    `app` module's `app_desc` (an `Application.Desc { application, capabilities }`) and runs it.
  - `runtime_loop.zig` defines `Runtime(comptime caps: PlatformCapabilities)`, a comptime-specialized
    struct that owns the fixed-timestep main loop: poll events → update → render → submit → present,
    gated at compile time by which capabilities are enabled. It owns program lifecycle only — no game
    scene data.
  - `Platform/graphics_backend.zig` and `Platform/window_system_backend.zig` select and wrap the
    concrete backend (currently Vulkan / GLFW) behind the same shape the runtime expects.
  - `shutdown.zig` installs a signal handler so `SIGINT` cleanly flips `is_running` and lets `run()`
    exit its loop (this is what the sandbox smoke-test workflow above relies on).
- **`sandbox/`** — a concrete `Application` (`sandbox/src/Application.zig`) declaring its own
  `PlatformCapabilities` and implementing `onInit`/`onDeinit`/`onUpdate`/`onEvent`/`onRender` (the
  method set `application/reflect.zig` expects — `onInit`/`onDeinit` are required unconditionally,
  `onEvent`/`onRender` only when the corresponding capability is enabled). `root.zig` wraps
  it as `app_desc` for the runtime to consume. Game/scene-specific data (camera, batch renderer,
  asset registry/manager) lives here, owned by the app — not by the runtime or engine core.
- **`build/`** — build-graph helpers, not runtime code. `app.zig` wires an `Application` module +
  `core`/`vulkan_api`/`glfw_api`/`utils` into an executable rooted at `src/runtime/main.zig`.
  `install.zig` handles platform install/packaging (plain install, portable, and macOS `.app` bundle
  with Info.plist generation and Vulkan SDK/MoltenVK bundling).
- **`src/tools/asset_manifest/`** — a standalone build-time tool (`AssetManifest`) that scans an
  assets folder and writes a manifest (`registry.txt`) consumed by `engine/asset`. Regenerated as
  part of the sandbox build (see `createSanboxApp` in `build.zig`).

### Design principles (from `docs/engine-charter.md` / `docs/module-boundaries.md`)

- Ownership stays explicit; no hidden global state, no engine-wide scene graph.
- `Runtime` owns the main loop and layer orchestration only; scene/game data belongs to the
  game/layer that uses it (e.g. a future `SceneRenderer`), not the runtime or engine core.
- Subsystems may keep their own subsystem-local data stores instead of a central ECS.
- It's fine to shape an API for future expansion, but unsupported cases must stay explicit (prefer a
  compile-time failure over an API that implies support the implementation doesn't have yet).
- Naming: `Graphics` for backend-neutral concepts, `Renderer` for frame-scoped engine behavior,
  concrete backend names only where a concept is genuinely backend-specific, `*_integration` for
  modules bridging two concrete implementations. `root.zig` is reserved for the root of an actual
  build module, not just a directory's re-export file.
- Avoid scene-graph complexity in the core for now.

Architecture decisions worth preserving across refactors go in `docs/adr/` (context/decision/
consequences/alternatives format) — check there for prior rationale before changing renderer/graphics
boundaries, resource ownership, or the app loop/threading model.
