# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

egg-9 is a small Zig game/graphics engine with a Vulkan backend and GLFW windowing, built around
explicit rendering control rather than a scene-graph engine. `sandbox/` is the sample app used to
exercise engine features. Zig `0.16.0` is required (see `build.zig.zon`).

## Build & run

**One build script, two intended shapes.** `zig build` at the repo root builds the engine *and*
the sandbox, so working on both together is a single command. That is a convenience of living in
this repo — **not** how a real project consumes egg-9. A downstream project declares egg-9 in its
`build.zig.zon` and reaches it with `@import("egg_9")` plus `b.dependency(...)`; that path is real
and has been exercised end to end (the sandbox was briefly built that way, all install kinds
included).

To keep the in-repo shortcut honest, `sandbox/build.zig` still goes only through the engine's
**public** build API — the same `App` and `assets` a consumer sees — never into `build/` internals.
The only difference is how it gets hold of the engine: `Modules` passed in directly where a
consumer would call `b.dependency`. If something the sandbox needs isn't reachable through
`build.zig`'s `pub` declarations, that's a gap in the public surface.

- `zig build` — build the engine and the sandbox app.
- `zig build sandbox` — build and run the sandbox app.
- `zig build test` — run the `asset`, `utils`, `core`, `engine`, `math` and `asset_tool`/`asset_ops`
  tests (registry/manifest/atlas JSON round-trips, uuid parsing, the artifact-path scheme, the default
  asset-name rule, `asset_tool add`'s reflective flag parsing, the atlas pixels-to-texcoords
  conversion, `BatchRenderer`'s draw order, view culling and camera bounds, and vector/matrix/transform
  maths). Scoped to those on purpose: it stays runnable while the rest of the tree is mid-refactor. Add
  modules to `addTests` in `build.zig` as they gain tests. **A module needs a
  `test { _ = @import(...); }` block in its `root.zig`** naming the files with tests — without it
  the test binary builds, reports success and runs nothing.
  - **Both halves are required, and the failure is silent twice over.** `math` demonstrated it: its
    fifteen tests ran nowhere because the module had no test step, and adding the step collected
    **zero**, because `root.zig` re-exports `Vector`/`Matrix`/`Transform` as `pub const` imports and
    that is not enough — Zig collects tests only from files the root pulls in *for analysis*. The step
    reported "success" either way. If a new test step shows no count in `--summary all`, that is this.
  - `src/vulkan` has no tests and is not in the step: it needs a device for nearly everything, and the
    one piece that does not — the bindless run bookkeeping — was deliberately left inside
    `ResourceManager` rather than extracted to be testable. See the procedure under `BatchRenderer`'s
    bindless notes for how its invariants are checked instead.
- `zig build asset-reg -- <command>` — edit `sandbox/assets/registry.json` through `asset_tool`:

  ```sh
  zig build asset-reg -- add --texture=textures/hero.png --color-space=srgb
  zig build asset-reg -- add --shader=shaders/post.frag --stage=fragment
  zig build asset-reg -- set --name=hero --color-space=srgb
  zig build asset-reg -- remove --name=hero
  zig build asset-reg -- list
  ```

  **Opt-in and never part of the default build**: it writes a committed source file, and the
  artifact graph is built from `registry.json` at *configure* time, so an asset you add is visible
  to the *next* `zig build`. The `--` is forced rather than chosen — see `build/assets/` below.
  Going through `zig build` is also deliberate: it is the ecosystem-normal shape for a dev tool
  (`npm run x -- args`, `cargo run --bin x -- args`, `./gradlew x`, both of the first two carrying
  the same `--`) and the only established one in Zig, where build steps are the toolchain's sole
  entry point. The binary is installed too, and `--registry` is optional — it falls back to the
  nearest `registry.json` at or above the working directory — so
  `cd sandbox/assets && ../../zig-out/bin/asset_tool list` works, which is also the route where the
  shell can complete the anchor-relative paths the registry stores.
- `zig build install` — builds and installs the app and its assets, into
  `<install-root>/Resources/Assets/`. For a `.default` build that is `manifest.json` alone beside
  the executable; the artifacts stay in the build cache and the manifest names them absolutely. For
  `portable`/`dist` the artifacts are installed beside it. Asset *sources* are not installed for any
  kind. There is deliberately no separate "build the assets" step — installing is what produces
  them, so there is only ever one copy and one location to inspect.
- `zig build -DSBInstallKind=portable|dist` — build the sandbox for portable/dist installation. The
  two differ **only on macOS**, where `dist` bundles MoltenVK and `portable` links against a local
  Vulkan SDK install; on Windows and Linux they produce identical output, since neither bundles a
  Vulkan library and neither installs sources.
- `zig build --fetch` — fetch all `build.zig.zon` dependencies (needed once for offline builds).

There is no lint command configured in `build.zig`, and test coverage is limited to `zig build test`
above; correctness is otherwise verified by building and smoke-testing the sandbox (see below).

### Verifying changes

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
  └─ asset                      asset vocabulary and file formats (utils, for `Uuid`)
  └─ core                       backend-agnostic interfaces (src/core/)
       └─ engine ("egg-9")      camera/rendering, built on core interfaces
            └─ sandbox          sample Application implementing the core.Application interface

glfw_api, vulkan_api            concrete backend implementations of core interfaces
       └─ runtime                glues backends + core + an Application into one executable
```

- **`src/core/`** — the engine's public, backend-agnostic contract. Key pieces:
  - `application/` — the `Application(config)` interface (create/destroy/update/on_event/on_render
    function pointers) and `RuntimeContext(config)`, which is how an app reaches runtime services.
    The comptime parameter is `Config` from `src/config/root.zig` (`window_system`, `graphics`,
    `assets`); it gates which fields and accessors exist, so calling a service that isn't enabled is
    a `@compileError`, not a runtime failure. `application/reflect.zig` adapts a concrete
    `Application.zig`-style struct (with `onInit`/`onUpdate`/etc. methods) into the
    function-pointer interface. **`onInit` is the only place an app receives services** — everything
    else gets `*anyopaque` → `*App`, so the app must copy what it needs out of the context.
  - `graphics/` — `Graphics.Context` (the backend-agnostic GPU abstraction: buffers, textures,
    pipelines, samplers, shader data, offscreen render targets).
    - **There is no `CommandPool` handle, and that is the second answer to this question.** It was one
      — every render system created its own and passed it to `Frame.commandBuffer` — and the giveaway
      was that `createCommandPool` took **no parameters at all**: one queue family, one set of flags,
      so no two pools in the engine could differ. A resource type with nothing to differ by, that
      every consumer creates exactly one of, is a service wearing a handle. Contrast
      `createShaderDataSetPool`, which takes capacities and a bindless flag and so is genuinely owned.
    - Per-system pools also bought nothing they appeared to. Vulkan pools are **externally
      synchronised**, so the granularity that matters is one per (thread × frame slot) — two systems
      on one thread wasted a pool, and one system recording from two threads would have raced.
      `vulkan/common.zig` already said "one per recording *thread*, not one per draw"; the code just
      did not follow it. The cost was a `vkResetCommandPool` per system per frame, since
      `resetCommandPools` iterated the whole map. `RenderContext` now owns one directly.
    - `CommandBuffer` is an **interface**, not a handle, deliberately: draws are the
      highest-frequency calls in the API, and a handle would put a hash-map lookup on every one.
      Handles are for things the backend owns across frames; interfaces are for scoped recorders.
    - **A method that declares an error must return it. Never `assert(false, …)` then `return`.**
      `utils.assert` compiles to nothing in ReleaseFast and ReleaseSmall, so that pattern is a no-op
      followed by a silent early return. `bindPipeline` and `bindShaderData` had it for a missing
      handle, which meant a release build bound nothing and drew anyway — a wrong frame with no
      diagnostic. `bindVertexBuffer`/`bindIndexBuffer` were the other failure of the same kind,
      `std.debug.panic` where the signature promised an error, so the error was unreachable in *every*
      mode. All four reach the app through vtab entries declared `anyerror!void`, and both consumers
      already wrote `try`; the channel was declared, plumbed, and unused. `assert` is for invariants
      no caller can break — `Swapchain.attachment`'s index came from `acquireNextImageKHR`, and
      `FrameContext`'s acquired-target count is structural. A missing handle is not one of those.
    - **A `void` cleanup path logs; it does not assert.** The second half of the same rule, for the case
      where there genuinely is no error channel. `cancelBufferWrite`/`cancelFrameBufferWrite`/
      `cancelTextureWrite` are what an `errdefer` calls, so they must not fail — and they used to
      `assert(false, …)` on a stale or wrong-kind handle, which is a no-op in ReleaseFast. Worse than a
      no-op on the wrong-kind arms: those skip `transfer_ctx.cancelWrite`, so the staging allocation is
      never handed back and a release build leaks staging memory where Debug panics. They log the handle
      and the error now. Verified by cancelling one write handle twice in a ReleaseFast build:
      `error.StaleWriteHandle` appears where there was silence.
    - `OffscreenTarget` is a render target the engine owns — a depth buffer, or colour for a later
      pass to sample. One handle stands for one image **per frame in flight**; the backend picks the
      right one, so two frames never write the same image. `Desc.format` decides depth vs colour — and
      decides the *attachment usage* too, which is why a target named in the wrong slot of
      `RenderPass.Desc` is `error.NotAColorAttachment`/`NotADepthStencilAttachment`. `RenderPass` used
      to hardcode `.depth_attachment` for every non-colour format, so a stencil-only target was
      transitioned as depth, and `Image.Usage.stencil_attachment` had no producer that any caller could
      reach.
    - **`Limits` is nine fields, not a transcription of `VkPhysicalDeviceLimits`.** It was the latter —
      a `_per_stage`/`_per_pipeline_layout`/`_per_shader_set` triple per descriptor type, which is
      Vulkan's accounting split and survives translation to nothing — re-derived with a fresh
      `getPhysicalDeviceProperties` on every call, and read by nobody. Each field now is one a consumer
      could act on, and it is queried once in `VulkanCore.init`.
      - `max_bindless_textures` is the one that earns its keep, and it comes from
        `VkPhysicalDeviceDescriptorIndexingProperties`, **not** `VkPhysicalDeviceLimits`. A bindless
        binding is bounded by the *update-after-bind* sampled-image limit — 1,000,000 on an M4 Pro,
        where the ordinary `maxPerStageDescriptorSampledImages` beside it is 256. `BatchRenderer.init`
        checks `Desc.max_textures` against it; those two numbers had been read off a device by hand and
        nothing had looked since. A `p_next` chain that is wired wrong reads 0, so a value of 1,000,000
        coming back is also the test that the query works.
    - **A clear value is an optional, not a union with a `none` arm.** `ClearValue{none, color,
      depth_stencil}` let a depth attachment be handed a *colour* clear value, while the colour
      attachment took a bare `ColorClearValue` and so could not say "load what is there" at all.
      `?ColorClearValue` and `?DepthStencilClearValue` make the first unrepresentable and give the
      colour path the second. `FullscreenPass` still clears despite covering every pixel — black beats
      stale contents on a dropped draw, which is a decision, not an oversight.
    - **`Context.resizeSurface` is not optional, and looks it on every platform anyone runs.** The
      swapchain rebuilds itself on `OutOfDateKHR`/`suboptimal` and takes the new extent from
      `VkSurfaceCapabilitiesKHR.currentExtent`, which is authoritative on macOS, Windows and X11 — so
      skipping this only delays the rebuild by a frame. On Wayland `currentExtent` is `0xFFFFFFFF` by
      design and the surface knows nothing but the size it was last told, so a caller that never calls
      it rebuilds at the original size forever. **Whoever created the surface calls it**, which is the
      sandbox, beside `SceneTarget.resize`. The alternative was a window→surface map on the runtime:
      new runtime state for a platform that cannot be exercised here, where having the owner do it
      keeps the path live everywhere. It had no caller at all until then, which is how it came to look
      like dead surface.
    - **`allocateShaderDataSet` returns `error.ShaderDataSetPoolFull`, not an absence.** "Pool is full"
      used to travel up as `null`, then a vtab `bool`, then an optional on `Context` — and both engine
      callers wrote `orelse return error.ShaderDataSetPoolFull`. An optional whose every consumer
      converts it to an error is an error.
  - `assets/` — `Assets(config)`, the asset service an app sees. A fat-pointer interface whose only
    implementation lives in `src/runtime/` — `core` cannot import `runtime`, so the interface has to
    live here. Same shape as `Presentation`.
    - **Loading and access are separate, deliberately.** `loadTexture`/`loadShader` carry the cost
      and the failure (decode, GPU upload, missing file) and are idempotent.
      `texture`/`shaderCode` never load and never fail — they return `null` when the asset isn't
      resident. Don't "helpfully" make access lazy again: that is what forces callers to resolve
      once and hold the *resource* handle, which in turn makes an asset impossible to unload or
      hot-reload without finding every holder. Per-use resolution keeps the manager the single
      point of indirection, and is only safe because resolving can't trigger a mid-frame decode.
      Callers are expected to substitute a placeholder on `null`. **There is no engine-provided one**
      — `BatchRenderer` used to hold a 1x1 white texture, but it only ever padded unused descriptor
      slots and was never reachable, and bindless removed the padding. A real placeholder would be a
      deliberate addition with an accessor.
    - Loads are **kind-typed** (`loadTexture`, not `load(Handle)`) so the graphics gate stays a
      `@compileError`; a union-taking `load` would carry the kind as a runtime value and a headless
      build could only reject `.texture` at runtime.
    - Resource handles are stable from load until unload and are **never reused**
      (`DistinctInt.next()` is monotonic), so a stale handle misses rather than aliasing a different
      resource. There is no refcount and no generation, so holding one across an unload is the
      caller's problem — another reason to hold the asset handle instead.
  - `renderer/` — the frame-scoped recording API. `rendering.zig` is the namespace; `Renderer` is
    **gone**, replaced by two types:
    - `Frame` is what `on_render` receives. Its only job is `commandBuffer()`, which vends a
      buffer that is already recording. **The app never submits** — the runtime submits every buffer
      vended in a frame, in the order they were vended. It takes **no pool** — see `graphics/` above;
      a compute or transfer family would arrive as an explicit overload beside it rather than by
      giving the default back a parameter.
    - `CommandBuffer` records the work: render passes, binds, draws, and
      `allocateTransientShaderDataSet`/`writeShaderData`. Those last two live here rather than on
      `Context` because they need the frame's slot, which only the recorder knows.
    - `RenderPass.Desc.sampled_targets` names the offscreen targets a pass reads. They are
      transitioned to `shader_read` *before* `beginRendering`, which is the only legal point —
      dynamic rendering forbids layout transitions between begin and end, so inferring the
      transition at `bindShaderData` time cannot work.
    - `RenderTarget` is the attachment *reference* (`.surface` or `.offscreen`), not a resource. A
      surface is as much a target as an offscreen image, which is why neither variant is `.target`.
  - `window_system/` — `WindowSystem.Context`, windows/events/surface creation, and the input
    vocabulary in `input.zig`, all backend-agnostic.
    - **`Key` is positional, `char_input` is layout-resolved.** `Key` names US-layout *positions*, so
      a WASD binding keeps its shape under the fingers on any layout — which makes it the wrong
      thing to build text from, since on AZERTY that `a` is the key labelled Q. Text comes from
      `char_input`. Both exist for that reason; do not collapse them.
    - Auto-repeat arrives as `KeyAction.repeat`, distinct from `press`, so text entry can honour it
      while a one-shot game action ignores it.
    - The `Key` enum and the GLFW mapping in `glfw/Backend.zig` are generated from the binding's own
      enum, and the mapping switch has no `else`, so Zig rejects it if the two fall out of step.
    - Losing focus releases everything held: no window system reports a key coming up while
      unfocused, so without `window_focus_changed` a key held at that moment stays down forever.
  - `input/` — `Input`, the polled state an app reads through `ctx.input()`.
    - It is a **fold over the event stream**, not a query: the zglfw binding exposes no `getKey` or
      `getMouseButton`, so held state cannot be asked for, only accumulated. `runtime/InputState.zig`
      does the accumulating.
    - Level *and* edge queries — `isKeyDown` for movement, `wasKeyPressed` for one-shot action,
      since a jump should fire once rather than every frame the key is held.
    - **`processEvents` clears the per-frame state before draining events, never after.** Inverted,
      every edge query and delta describes the previous frame, which presents as input lag and is
      near-impossible to trace back here.
    - `cursorDelta` suppresses its first value, or the initial delta spans from the origin to
      wherever the pointer happens to be — as a mouse-look input, a violent snap.
  - `assets/Atlas.zig` — a loaded atlas: the page texture plus its layout resolved into normalised
    rects. **This is where the format's pixels become texture coordinates**, because `src/assets/` is
    pure std and cannot speak `math`. `Sprite.transform` owns the one subtle conversion:
    `spriteSourceSize.y` counts down from the sprite's top while world +y is up, so placing trimmed
    content needs a flip, and it lives in one method rather than at every call site. Sizing a quad
    from `Sprite.size` (the *untrimmed* bounds) is what makes a trimmed and an untrimmed export of
    the same art render identically.
  - `presentation/` — `Presentation`, ties a window to a swapchain/surface for presenting frames.
- **`src/engine/`** (module name `egg-9`) — higher-level engine features built purely on `core`
  interfaces, in two directories: `camera/`, and `rendering/` holding `BatchRenderer`,
  `FullscreenPass`, `SceneTarget` and `TextureTable` flat beside a shared `rendering/shaders/`. The
  engine re-exports `core`'s interfaces alongside its own.
  - **`camera/` sits outside `rendering/` deliberately.** A camera is a *view*, consumed by whatever
    draws (`BatchRenderer.render(frame, camera)`) — not a thing that records draw work, which is what
    `rendering/` means. It also has no shaders and no GPU resources.
  - **There is no `pub const rendering` for that directory, and there must not be.** `root.zig`
    already exports `rendering = Core.rendering`, the frame-scoped recording namespace
    (`Frame`/`CommandBuffer`/`RenderPass`). The directory and that namespace would collide, so the
    three types stay exported flat as `engine.BatchRenderer`/`FullscreenPass`/`SceneTarget` — which
    is also why grouping them on disk needed no change in `sandbox/`. Adding the namespace export is
    the tidy-up to resist.
  - The GLSL is pooled in `rendering/shaders/` rather than sitting beside each pass, because
    `batch_renderer/` and `fullscreen_pass/` existed only to hold one `.zig` plus a `shaders/` folder.
    The `.zig` files reach the compiled SPIR-V through anonymous *module* imports
    (`@embedFile("batch_vert_shader")`) attached in `build/internal/modules.zig`, never by path, so
    moving the sources touched only that file's four `b.path(...)` calls.
  - **Asset loading does not live here.** See `src/assets/` above for the formats and
    `src/runtime/AssetManager/` for the loader. `engine/root.zig`'s `asset` facade re-exports the
    vocabulary and all three file formats, and deliberately has no `Manager`/`Config`: the loader is a
    runtime service reached via `ctx.assets()`, not something an app constructs.
  - **`root.zig` is the engine's surface, and `Core` is private so that it is.** It used to be
    `pub const Core = @import("core")`, which made every curated re-export below it a second spelling
    of something already reachable — `engine.Graphics` and `engine.Core.Graphics` being one decl — so
    the facade could be bypassed and nothing had to choose it. With that private, the remaining
    duplicates became visible and went: flat `Config`/`GraphicsApi`/`WindowSystemApi`/`RuntimeContext`
    restated `application.*`, under neither spelling read by anything. `asset` is snake_case because
    it has no top-level fields, which is this file's own test for a namespace.
  - **`rendering/TextureTable.zig` is the bindless table both passes own one of.** The sampler at
    binding 0, a runtime-sized texture array at binding 1, and the layout, pool and set carrying
    them — which `BatchRenderer` and `FullscreenPass` each built by hand, four blocks of it
    byte-identical. **One instance per renderer, not one per engine**: the reasoning above about the
    table not belonging on `Graphics.Context` is untouched, since each owner still gets its own index
    space. Only construction and teardown are shared.
    - Handing out *elements* stays with the owners, which is the line to keep: `BatchRenderer` assigns
      from a hash map of texture handles, `FullscreenPass` takes a per-frame run from
      `Context.writeOffscreenTarget`. Those share nothing but the table they index.
    - The capacity was the real defect it fixes. It has to agree in two places — the binding's `count`
      and the pool's `textures` — and both files declared it twice with nothing checking the two
      matched. `TextureTable.init` is now the only place either appears, and it validates against
      `Limits.max_bindless_textures`, which `BatchRenderer` did and `FullscreenPass` did not.
  - **`Orthographic.Projection` is a union, not a height plus a mode flag**, so each convention
    carries only the parameter it needs and no field is ever meaningless. `fixed_scale` (pixels per
    world unit) keeps things the same size on screen and reveals more or less world on
    *both* axes; `fit_height`/`fit_width` pin one axis's world extent, which fixes the field of view
    in that axis at the cost of rescaling content when the window changes in it. This is a visible
    gameplay decision — a fitted axis means a player can widen the window to see further — so the
    camera makes the app choose rather than assuming, which is why `Desc.projection` has no
    default. `zoomBy` exists because the scalars move in opposite directions: zooming in *raises*
    pixels-per-unit but *lowers* a fitted extent.
    - **The camera keeps the transform, not just the matrices it derives.** It stored only
      `world_matrix`/`view_matrix`, so a caller that wanted to *amend* its transform — which is what a
      pan is — had to keep its own copy and push the whole thing back in. The sandbox did exactly
      that, with a field comment saying why. `transform()` returns it; two sources of truth for one
      value is not worth the 24 bytes saved.
    - **`clampZoom` exists so clamping does not mean poking the union.** Bounds on a zoom are the most
      ordinary camera operation there is, and `zoomBy` alone could not express them — so the sandbox
      wrote `camera.projection` directly and read `.fixed_scale` off it *without checking the tag*,
      which is a panic the day the projection becomes `.fit_height`. The bounds are necessarily in the
      active variant's own units, which is irreducible for the same reason `zoomBy` exists, and
      `zoomScalar` reads whichever scalar is live.
    - `Orthographic.zig` is PascalCase because it has top-level fields, which is this file's test for
      a type. It was `orthographic.zig` beside three correctly-cased siblings in `rendering/`.
  - **`BatchRenderer` is immediate, not retained: `draw` records, `render` consumes and clears.**
    It held a generational slot map of quads addressed by `QuadId`, and that was deleted. A retained
    store earns its keep by skipping vertex rewrites for unchanged quads, holding persistent GPU-side
    data, or amortising a culling structure — and it collected none of them, because `render`
    rewrites every vertex every frame and must, the vertex buffer being `max_frames_in_flight`
    separate allocations. What it cost was a second copy of data the entity already owns, a `QuadId` the
    entity had to carry, and a mirroring discipline where an entity mutation that forgot to write
    through left two sources of truth disagreeing. Scene data belongs to whoever owns the entities;
    see `sandbox/src/Application.zig`, whose flat `Sprite` array is the shape entity storage is
    headed for.
    - **The draw buffer is scratch, not storage.** `draws` lives on the renderer only to
      keep its capacity across frames, exactly as `order` does. Nothing holds an index into it past a
      frame, which is the whole difference from the store it replaced — no generations, no free list,
      no staleness rules.
    - `render` **`defer`s the reset**, so every path clears including its early returns. A
      recorded draw surviving into the next frame is replayed and then accumulates: a slow leak and a
      scene that never clears. `test "draws do not survive the frame that recorded them"` pins it.
    - **One `MultiArrayList(Draw)`, not three `ArrayList`s** — for the correctness first: one
      `len` and one allocation mean the columns cannot disagree in length, where three independent
      lists could have an append succeed on some and fail on others, and every index in `render`
      reads all three at one position. The three-list version needed an `ensureUnusedCapacity` on
      each before appending to any, plus a test pinning their lengths; `MultiArrayList` makes that
      state unrepresentable instead of tested.
    - **Three fields, split by access pattern, not by field.** `depth` is read `O(n log n)` times by
      the sort and by nothing else; `texture` once per quad by the batcher; `quad_data` once per
      quad by the vertex write. Splitting `quad_data`'s four fields into columns as well would turn
      one random access per quad into four, since the draw order is sorted and the columns are not
      walked in step. `order` stays a separate `ArrayList` because it is a *filtered* subset — its
      length is its own. `items(.field)` recomputes a slice per call, so hoist it out of loops.
    - `Quad.transform` is a **`Transform2D`, not the `Mat4f` it becomes**: 24 bytes against 64, it is
      what callers already hold (`Atlas.Sprite.transform` returns one), and the matrix is built once
      per quad in `writeQuadVertices`, amortised over four vertices. The narrowing is deliberate —
      an arbitrary or skewed matrix is not expressible, which is correct for a 2D quad renderer.
    - `begin`/`draw`/`end` was rejected: three calls with an ordering requirement is a state machine,
      and forgetting `begin` piles quads up across frames silently. A consumer that resets cannot be
      mis-sequenced.
    - What would push the buffer back out into a caller-owned `DrawList`: a second consumer of the
      same draws (a glow or shadow pass reading what the main pass drew), or building the list
      off the render thread. Neither is true today, and the extraction is mechanical — move two
      fields and `draw` into a struct and have `render` take it.
  - **Quads are drawn farthest first, by a stable sort, with no knob.** The key is
    `transform.translation.z`, extracted by `draw` into the `depths` column — still *derived* rather
    than supplied, because it must agree with what the depth test sees: `writeQuadVertices` gives
    every local vertex `z = 0` and `Transform2D.mat4` puts translation in column 3 — `Mat4f` is
    `[column_count]@Vector(row_count, T)` — so a quad's vertices all land on exactly that z. Extracting it at submission rather than gathering it during the sort
    is what lets the comparator read a contiguous `[]const f32`.
    - **Stability is load-bearing.** Everything at one z is the common 2D case, and an unstable sort
      would let tied quads swap between frames — flicker that is near-impossible to trace back here.
      `std.mem.sort` (block sort), never `std.mem.sortUnstable` (pdq).
    - No `front_to_back`/`none` modes: the first is for an opaque pass and blending is always on
      here, the second only helps a caller who sorted by something better. Add them with a second
      kind of pass. Stability means a pass that leaves everything at z=0 already gets the order its
      quads were handed to `draw` in.
    - The pipeline names `.less_or_equal` rather than taking `DepthState`'s `.less` default.
      Farthest-first order means a later quad at the *same* depth must paint over the earlier one;
      under `.less` it is rejected, which silently occludes co-planar sprites — the common 2D case.
  - **Textures are bindless, and the table belongs to the renderer.** `BatchRenderer` holds one
    persistent descriptor set — sampler at binding 0, a `Desc.max_textures` array (default 4096) at
    binding 1 — and `textureIndex` assigns a slot the first time a texture is drawn. It replaced a
    16-slot array that closed a batch whenever a seventeenth texture appeared and rewrote **17
    descriptors per batch every frame**. Now nothing is written per frame, and `render` issues
    **one** `drawIndexed`. Measured: 41 distinct textures render in 1 draw where the old path needed 3.
    - **The table is *not* on `Graphics.Context`.** A draft put `textureTableLayout()`/
      `textureTableSet()` there; those are Vulkan descriptor concepts on the backend-*agnostic*
      contract and do not survive translation to Metal argument buffers or D3D12 descriptor heaps.
      The renderer already owns its layout, pool and sets, so owning the table is the existing model
      rather than a new one, and there is no engine-wide singleton.
    - **What would force a global table:** a second consumer of the same indices, or indirect draws
      where a GPU buffer holds an index without knowing which renderer consumes it. Both need an
      index that means the same thing everywhere. Until then the duplication is one ~100 KB
      descriptor array per renderer.
    - **`UPDATE_AFTER_BIND` is mandatory, not incidental.** Without it the array is bounded by
      `maxPerStageDescriptorSampledImages` — **256** on an M4 Pro — instead of
      `maxPerStageDescriptorUpdateAfterBindSampledImages`, which is **1,000,000** there. Both numbers
      were measured before any of this was written. It is also what makes writing a slot legal while
      the set is bound and command buffers referencing it are pending.
    - `ShaderData.Binding.bindless` is **per-binding, not a capability switch** — there is no
      non-bindless path, since `Features.descriptor_indexing` is required at device selection. The
      flag exists because one layout mixes kinds: only the array wants partially-bound semantics, and
      setting them on the sampler would relax validation worth keeping. `SetPoolDesc.bindless` must
      agree with the layout or allocation fails.
    - **Slots are assigned monotonically and never reassigned**, which is what makes a mid-frame write
      safe: no live entry is ever overwritten. They are also never reclaimed — see the streaming note
      under "Known gaps".
    - **Transient descriptor sets are gone entirely, and bindless is what let them go.** They existed
      for one case: an offscreen target is one image *per frame slot*, so a descriptor naming one had
      to be written inside the frame that read it, which meant a set allocated and written every
      frame. `FullscreenPass` was the only consumer — two descriptors a frame — and it kept alive a
      per-frame walk of every descriptor pool, a second per-frame walk of every descriptor *set* that
      restarted from the top for each one it removed, `TransientSetPool`, `Set.frame_index`, and
      `CommandBuffer.allocateTransientShaderDataSet`/`writeShaderData`. Same shape as the command-pool
      problem: a generalization with one consumer, carrying a per-frame loop.
    - The replacement: `Context.writeOffscreenTarget` puts *every* frame's image into a bindless
      binding as one run, and `CommandBuffer.offscreenTextureIndex` says which element the recording
      frame should sample. The caller pushes that as a shader constant. `SetPoolUsage` collapsed to a
      single kind and the enum went with it; `RenderContext.begin` no longer takes a `ResourceManager`,
      because resetting those pools was its only use for one.
    - **The backend chooses where a run goes, not the caller.** A caller naming a base element would
      have to know how many elements the run consumes, and that is the frame depth. `writeOffscreenTarget`
      is idempotent so callers need track nothing, which is why `FullscreenPass` holds no map.
    - **Runs are reclaimed when a target is destroyed.** Found by testing: `SceneTarget.resize`
      destroys and recreates its target, so without reclamation each resize leaked a run and ~10
      resizes exhausted the binding. Verified at 20 consecutive resizes, where the indices stay at
      0..N-1 rather than climbing.
    - Verified that the index tracks the frame depth rather than sticking at slot 0 — a bug that
      would render correctly at depth 1 and tear at 3. At depths 1/3/4, over 20 consecutive resizes
      each, the observed indices are exactly {0}, {0,1,2}, {0,1,2,3}.
    - **This is checked by a procedure, not a test, so here is the procedure.** The bookkeeping lives
      inside `ResourceManager` and touches the device, so there is nothing `zig build test` can reach;
      an extraction that would have made it testable was considered and rejected as the wrong place to
      split. To re-check after changing any of it: print `params.source_index` in
      `FullscreenPass.render`, drive ~20 destroy/recreate cycles of the scene target from
      `Application.onUpdate` with a different size each time, and confirm the distinct indices are
      exactly `0..frames-1` with no `error.OffscreenTableFull`. Repeat at
      `max_frames_in_flight` 1 and 4. A climbing base means reclamation broke; an index stuck at 0
      means the frame slot is not being added.
    - **Reserve, write, commit — in that order, and nothing mutates before the write.** The descriptor
      write is the only fallible step, so `writeOffscreenTarget` picks a run and buys every map slot it
      will need *first*, and records the placement and the cursor together *after*. The order used to
      be take-then-fix-up: it popped a recycled run off the free list before the write and advanced the
      cursor after recording the placement, so a failure in between either lost the run or left the
      next target with the same base — **two targets aliasing one run**. Buying the capacity up front
      is also what lets the eventual release `appendAssumeCapacity`; that append was a `catch {}` after
      the placement had already been removed, which dropped the run permanently.
    - **A destroyed set's runs go with it.** `freeShaderDataSet` and `destroyShaderDataSetPool` purge
      the placements, cursors and free runs keyed by the set. Nothing did, so entries keyed by a freed
      handle survived for the process — `FullscreenPass.deinit` destroys its pool with a live placement
      on every run. Target runs are *recycled*, set runs are *forgotten*: the table space belongs to
      the set, and the set is gone.
    - **The maps are `ArrayHashMap` so a release is one downward `swapRemoveAt` pass.** A `HashMap`
      iterator cannot survive a `remove`, which is why both release paths used to restart from the top
      for every entry they dropped — the same quadratic walk whose per-frame twin got deleted above.
      The free runs are one flat list, not a list per binding: there is one entry per live target per
      set, so a scan costs nothing and a single `ensureUnusedCapacity` makes the release infallible.
    - A target must be created with `sampled = true` to go in a table
      (`error.OffscreenTargetNotSampled`). `Target.sampled` was stored and never read, which is what
      pointed at the missing check.
    - **Per-frame *buffer* descriptors are unsupported**, and deliberately so: a descriptor naming a
      dynamic uniform or storage buffer is frame-scoped for the same reason an offscreen target is,
      and frame-scoped writes are gone. Nothing needs it — `BatchRenderer`'s dynamic vertex buffer is
      bound as a vertex buffer, not through a descriptor — and `getBuffer` rejects it explicitly.
      Restoring it means a bindless *buffer* table, which is this same pattern again.
    - Resolution happens in `render`, not `draw`. `draw` stays a plain append with no device call,
      which is what keeps the ordering and culling logic testable without a GPU, and it means only
      quads that survived culling cost a lookup.
  - **Capacity grows; it is not a cap.** `Desc.max_quads` (default 1024) sizes the vertex and index
    buffers, and `render` doubles them when a frame submits more rather than returning
    `error.TooManyQuads`. `draw` already grows its own columns, so the cap was only ever about the GPU
    buffers. Measured: 100k quads renders from the 1024 default via growth, with no validation
    complaints. Budget it — a quad is 160 B of vertex data and the vertex buffer is *dynamic*, so
    100k quads is 48 MB at a frame depth of 3.
    - **Indices are `u32`, and that is load-bearing.** They were `u16`, which silently capped the
      renderer at **16383 quads** — `base_vertex` is `quad * 4`, so quad 16384 needs vertex 65536,
      which is a `@intCast` panic in Debug and a truncation that draws garbage in Release. The
      ceiling was invisible because the capacity (then `max_batch_size`, now `Desc.max_quads`) was
      1024, a sixteenth of it. Confirmed by
      putting `u16` back and watching 20k quads abort with "integer does not fit in destination
      type". The cost is 24 B of index data per quad instead of 12.
    - `uploadIndexData` heap-allocates its staging array. At 100k quads it is 2.4 MB, which no stack
      survives; it was a stack array when the count was fixed at 1024.
    - **`grow` must `flushUploads` before destroying the old buffers.** `createQuadBuffers` *stages*
      the new index data, and `destroyBuffer` refuses to run while any transfer batch is pending —
      it cannot tell our upload from an asset load mid-flight. Without the flush the first growth
      panics with "Cannot destroy buffer while transfer uploads are pending", which is how this was
      found. The flush also covers the unrelated-pending-upload case.
    - **Four `destroy*` calls wait for device idle; five do not, and the split is a property of what
      the resource is.** `destroyBuffer`, `destroyTexture`, `destroyOffscreenTarget` and
      `destroySurface` own images or memory an in-flight frame may still be reading, and there is no
      deferred-destruction queue to put the work on instead. `destroySampler`, `destroyPipeline`,
      `destroyPipelineLayout`, `destroyShaderDataLayout` and `destroyShaderDataSetPool` do not: nothing
      reads through them once the command buffer that bound them has been recorded. Documented on
      `core/graphics/Context.zig` so a consumer can see it without reading the backend.
      - `destroyTexture` was the one that did not wait, and it is the one where the gap mattered most.
        Its assert covers only an *open* write and `hasPendingBatch` only an *unsubmitted* transfer
        batch; neither covers a submitted-but-unfinished copy, or an in-flight frame whose bindless
        descriptor still names the view. **Validation cannot see it either** — `PARTIALLY_BOUND` and
        `UPDATE_AFTER_BIND` exist precisely to stop the validator checking stale table elements, so an
        unloaded-then-sampled texture produces no diagnostic at all. That is why this was argued from
        the code rather than reproduced.
      - All of them are affordable only because every caller is teardown, a load error path, or an
        explicit `unload` — never a frame. **Eviction is what breaks that**: a streaming engine unloads
        constantly and a device stall per eviction is pathological, so the whole arrangement has to
        become a deferred-destruction queue keyed on frame completion when streaming lands. That is the
        change which retires this bullet, not a tuning of it.
      - A failed wait is logged and the destroy proceeds. `destroySurface` used to `return` instead,
        which leaked the swapchain it had been asked to destroy — giving up on the wait is strictly
        worse than continuing without it.
  - **View culling lives in `render`, is unconditional, and is narrow-phase.** It runs in the same
    walk that builds `order`, before the sort, so what is offscreen costs nothing to order either —
    and before the capacity check, so offscreen quads never force a grow.
    - **Not in `draw`**, which has no camera. Hoisting the camera to a field set before the draw loop
      to make it possible would put back exactly the begin/draw/end sequencing the submission API
      exists without.
    - **No knob.** There is no reason to want offscreen geometry drawn, unlike the sort-order
      question where a future opaque pass genuinely wants the opposite. A pipeline that displaced
      vertices would break the bound — the knob would belong to that pipeline, not to culling.
    - `quadBounds` ignores `source`: it moves texture coordinates, never geometry. It is **exact
      unrotated and conservative rotated**, which is the only safe direction — keeping an offscreen
      quad costs one vertex write, dropping a visible one leaves a hole. `Orthographic.worldBounds`
      makes the same trade and is derived from `world_matrix` rather than `visibleExtent` alone,
      since the camera's own scale lives in the transform. Tests project the bound's corners through
      the real `viewProjectionMatrix` rather than re-deriving the expected numbers, which is what
      makes them catch a bound that disagrees with the matrix the shader uses.
    - **This does not save walking your entities** — by the time a quad is here its entity has been
      touched and its `QuadData` copied. Skipping entities wholesale is broad-phase, needs a spatial
      structure, and belongs to whoever owns them: the renderer has no idea how the world is laid
      out. Both are worth having; this one is nearly free and holds regardless of what the caller
      submits.
  - **`SceneTarget` owns the colour and depth images; renderers borrow them.** Format, size and
    recreation always travel together — a target cannot be resized without knowing its format, and a
    pipeline built against it is valid only while that format holds — so one type owns all three and
    `resize` is one call. `BatchRenderer` holds a `*const SceneTarget`, which is what makes a resize
    invisible to it: the handles change, the formats do not.
    - The owner sits *above* the things that submit draws, which is where every engine puts it
      (URP's `UniversalRenderer`, Godot's `RenderSceneBuffersRD`, Unreal's `FSceneTextures`). Pushing
      ownership down into a renderer instead would mean two renderers cannot share a depth buffer,
      two renderers each blit and the second clobbers the first, post-processing has no seam to live
      in, and format becomes a renderer property when renderers sharing a scene must agree on it.
    - The surface is deliberately not a `SceneTarget` variant: a swapchain image resizes itself and
      belongs to the presentation path, so there is nothing to manage. `BatchRenderer` therefore has
      no direct-to-surface path — that is a type error, not a silent gap, and `FullscreenPass` is
      what writes to a surface.
    - **The scene format is the engine's choice, never the surface's**, and defaults to
      `r16g16b16a16_sfloat` — linear, 16-bit float. Every pipeline that draws into a scene is built
      against this format (`BatchRenderer.createPipeline` takes `target.desc.color_format`), so
      inheriting the swapchain's would make all of them depend on whatever the driver offered;
      `Swapchain.selectSurfaceFormat` even falls back to `formats[0]` when neither preferred format
      exists. Pinning it leaves exactly one pipeline — `FullscreenPass` — coping with the device's
      choice, which is that pass's job.
    - Linear float rather than an 8-bit display format because a scene is **scene-referred**:
      blending belongs in linear space, values above 1.0 have to survive for exposure and bloom to be
      possible, and tonemapping needs something to tonemap *from*. An 8-bit surface format has
      already discarded all three. The cost is 8 bytes per pixel instead of 4, which scales with
      resolution rather than with scene complexity. The `Desc` field still exists, so an app that
      wants LDR can say so.
  - **`FullscreenPass` is a blit, not a quad**, which is why it is not a `BatchRenderer` holding one.
    It has no camera, no transform, no batching, no depth and no blending, and the standard
    full-screen *triangle* is generated from `gl_VertexIndex`, so it binds no vertex or index buffer
    at all. Routing it through a quad renderer meant computing aspect → world extent → quad scale →
    view-projection only to arrive back at the identity, and re-deriving that scale on every resize.
    It is also where post-processing goes: a straight copy is the degenerate case of a pass that
    tonemaps or grades.
    - **It converts scene-referred to display-referred, which is the reason the scene format can be
      pinned.** The scene is linear fp16; the output is whatever the device gave us. Against an sRGB
      attachment the hardware encodes on write and the shader must *not*, or the curve is applied
      twice; against any other format the shader must. `FullscreenPass` decides once at `init` from
      the output's format (`isSrgb`, by name — `Format.Color` mirrors Vulkan's spelling and the
      backend maps it by reflection, so an enumerated list would be a second thing to keep in step)
      and passes the answer as a push constant.
      - **`srgb` is matched as a name *segment*, not a suffix.** It was `endsWith(…, "_srgb")`, which
        is right for `b8g8r8a8_srgb` and wrong for `a8b8g8r8_srgb_pack32` — a legal surface format
        that `selectSurfaceFormat`'s `formats[0]` fallback can reach. Wrong in the worse direction:
        `encode_srgb` goes true, the shader applies the curve, the hardware applies it again, and the
        only symptom is a washed-out image. Pinned by a test that fails against the old suffix check.
    - The non-sRGB branch is **explicit rather than implicit** precisely because it would otherwise
      rot: `Swapchain` prefers sRGB and virtually every device offers it, so that path would never
      run here. It was verified by temporarily making `selectSurfaceFormat` prefer `b8g8r8a8_unorm`
      and confirming `encode_srgb` flipped to true and the frame still rendered clean.
    - The encode is the exact sRGB transfer function, not a 2.2 gamma approximation — the linear toe
      below 0.0031308 is what keeps darks from crushing, and it is what the hardware path does, so
      the two agree.
    - Orientation is an identity copy without a flip, unlike `writeQuadVertices`: `uv.y = 0` maps to
      NDC `y = -1`, which is the top in Vulkan, and samples texel row 0, which is also the top. The
      quad path needs its V inversion because `orthographic` negates Y so world +y is up; the
      triangle writes NDC directly and needs none.
- **`src/vulkan/`** and **`src/glfw/`** — concrete backend implementations. `vulkan/backend.zig`
  exposes `Backend(config: Graphics.Config)`, which implements `core.Graphics.Context` and owns real
  GPU resources; `vulkan/Resources/` owns lifetime/tracking for buffers, images, pipelines,
  swapchains, etc. `vulkan/Loader.zig` dlopens `libvulkan`/MoltenVK and resolves
  `vkGetInstanceProcAddr` at *runtime* (constructed via `graphics_backend.Bootstrap.init` in
  `src/runtime/Platform/graphics_backend.zig`) — this used to be a build-time concern
  (`build/vulkan_loader.zig`, now deleted); Vulkan library loading moved to the runtime as part of the
  runtime taking over process startup. `Loader.has_loader` records whether a Khronos loader was
  opened or an ICD directly (a macOS dist build bundles only MoltenVK): layers and
  `VK_KHR_portability_enumeration` are *loader* features, so both are dropped when it is false —
  requesting either against a bare ICD fails instance creation outright.
  `vulkan/core.zig` heap-allocates the `vki`/`vkd` dispatch tables on purpose: `instance`/`device`
  are proxies holding a pointer to their table, and `VulkanCore` is returned by value then copied
  into `VulkanBackend` and again into `Runtime.graphics` — inline tables would leave those proxies
  pointing at a dead stack slot, which Debug survives on stale memory and Release does not.
  `glfw/` implements the window-system side the same way. Modules named
  `*_integration` (e.g. `vulkan/window_system_integration.zig`) intentionally bridge two concrete
  backends (e.g. Vulkan WSI ↔ GLFW) across what would otherwise be a subsystem boundary.
  - **Frame pacing is `VulkanConfig.max_frames_in_flight`, comptime, default 3.** The app declares it
    beside `enable_rendering`, `Backend(cfg)` binds `const frames = cfg.max_frames_in_flight`, and
    every per-frame type takes it as `comptime frames: u32` and sizes its arrays `[frames]` exactly.
    There is **no ceiling and no `slot_count`** — both are gone, along with the
    `EGG9_MAX_FRAMES_IN_FLIGHT` reader and `core.Handles.max_frames_in_flight`. `Handles` carries no
    pacing policy at all now; a resource that needs the depth is parameterized on it.
    - **It is a plain field, not a `comptime` field.** The value is comptime-*known* because
      `Backend` takes `comptime cfg: VulkanConfig` — that is what lets it be an array length.
      Writing `comptime max_frames_in_flight: u32 = 3` would pin it to the default and no app could
      choose 1, 2 or 4, which is the whole point of the field. Do not "tidy" the keyword in.
    - Parameterized on `comptime frames: u32`, not on `VulkanConfig`: one number is all any of them
      needs, and it matches `Queue.Queues(comptime cfg: Queue.Config)` taking a subsystem-local
      config translated by `queueConfig`. Seven types carry it —
      `Buffer.Slots`, `CommandPool.PerFrameCommandPool`, `Target.OffscreenTarget`, `Swapchain`,
      `ResourceManager`, `RenderContext` and `RenderPass`. The last three are generic only because they
      *hold* the others — `RenderPass` purely for its `*const ResourceManager` field. `FrameContext`
      is not generic: it has no per-frame arrays.
    - **A `frame_index` parameter is a *slot*, already reduced to `0..frames`.** `RenderContext` is the
      only thing that holds the frame counter and it reduces once; `Buffer.Slots.forFrame` and
      `Target.OffscreenTarget.imageForFrame` both assert the range rather than one of them applying a
      second `% frames`. They used to disagree — `forFrame` wrapped, `imageForFrame` indexed raw — so a
      caller handing one a raw counter would have silently aliased a slot and overrun the other.
    - **An out-of-range depth is a `@compileError`** in `Backend(cfg)`, range 1..8. The bound is no
      longer about array waste (there is none): the arrays are exact, so a typo'd `30` creates 30
      `VkCommandPool`s, 30 images per offscreen target and 30 whole allocations per dynamic buffer.
      Depths above 4 are also already pathological for input latency.
    - `max_swapchain_images` is a **separate ceiling and deliberately stays** — the driver chooses the
      image count, so `attachments` and `render_finished` semaphores are per swapchain *image* with a
      live `image_count` behind them, while `image_available` and submission trackers are per frame
      slot. That asymmetry is why `Swapchain` keeps one of each.
  - **`Buffer.Slots` is a union, not an array plus a count.** `static: Buffer` versus
    `dynamic: [frames]Buffer`, so "a static buffer keeps a single allocation" is a property of the
    type rather than a `slot_count == 1` check, and `forFrame`'s
    `error.DynamicBufferNeedsFrameScopedWrite` falls out of the tag instead of being a guard. The old
    shape sized *every* buffer to the ceiling and distinguished the two at runtime.
  - **Dynamic buffers are the one per-frame resource whose per-slot payload is not handle-sized**,
    which is why the depth has an upper bound at all. `Buffer.Slots.dynamic` gives one
    `createDynamicBuffer` handle `max_frames_in_flight` whole `VkBuffer`s, because "dynamic" means the
    CPU rewrites it every frame through a persistent mapping — a single allocation has frame N
    overwriting bytes frames N-1 and N-2 are still reading, with no copy to order against. So their
    GPU memory multiplies by the depth (`BatchRenderer`'s vertex buffer: 160 KB → 480 KB at the
    default 3). Sizing one for a worst-case batch pays that price once per frame slot.
    `Buffer.Slots.static` keeps a single allocation — nothing rewrites it per frame.
    - Writing one needs the frame's slot, so `beginBufferWrite`/`endBufferWrite`/`cancelBufferWrite`
      exist on **`CommandBuffer`**, for exactly the reason `writeShaderData` does. The `Context`
      forms remain because `uploadBufferSlice` is built on them for static buffers, but they reject a
      per-frame buffer with `error.DynamicBufferNeedsFrameScopedWrite` rather than silently writing
      slot 0. Descriptor writes naming a dynamic uniform or storage buffer are frame-scoped for the
      same reason, mirroring offscreen targets.
  - **Uploads are not tied to frames.** Staged copies go to a *transfer queue* on their own
    timeline, submitted by `TransferContext.submit` whenever a batch is ready — never as part of a
    frame. `Backend.submit` is therefore just render work plus presentation sync. This is the
    documented pattern for streaming engines, not an invention; see Khronos's "Non-Blocking Data
    Uploads" and "Synchronization and Streaming" tutorial chapters.
    - **Residency is per-resource, not per-frame.** `AssetManager` records the upload ticket on each
      entry, and `Assets.texture()` returns `null` until the transfer queue has passed it. *Resident*
      means "the GPU finished the copy", not "`loadTexture` returned". Callers substitute a
      placeholder of their own — see the note above, there is no engine-provided one;
      `Assets.waitUntilResident` blocks, and is for startup paths only.
    - The frame submission still carries a timeline wait on the transfer queue's **already
      completed** value. That is for *memory visibility* — a semaphore signal alone does not make
      another queue's writes visible — and it costs nothing, because the residency gate guarantees a
      frame only touches resources whose transfers already finished. Do not mistake it for a
      scheduling dependency and do not remove it.
    - `Queue` is deliberately thin: `submit(allocator, SubmitDesc) !SubmissionTicket`. There is no
      submission builder and no tracker state machine — those existed to let transfer, render and
      swapchain feed one submission, and the two-phase registration is what forced the
      `recording/queued/cancelled` states. Each system now composes its own `SubmitDesc` and stores a
      plain `?SubmissionTicket`, so a failed submit simply leaves every slot untouched.
    - `EGG9_TRANSFER_QUEUE=dedicated|graphics` (default `dedicated`) picks the family. A
      transfer-only family is separate DMA hardware; the graphics family always *supports* transfer,
      so capability is never the question. Forcing `graphics` on hardware that has a dedicated family
      is the only way to exercise the shared path there — and conversely, a machine with no dedicated
      family (MoltenVK, most integrated GPUs) never exercises concurrent sharing at all.
    - Resources written on transfer and read on graphics use **concurrent sharing** when the families
      differ (`core.Handles.sharingWithTransfer`), not ownership transfers. An acquire barrier would
      have to be recorded into a *graphics* command buffer, coupling uploads back into the frame they
      were separated from. The cost is possibly losing image compression; `Swapchain` already makes
      the same trade for graphics/present.
  - **Memory goes through VMA** (`zigsel/vma`, which compiles VulkanMemoryAllocator and links
    libc++ inside its own static library). The allocator is created in `VulkanCore.init` after the
    device, destroyed before it, and carried on `core.Handles`, so `createBuffer`/`createImage`
    allocate and bind in one call. `Resources/Memory.zig` is gone — `findMemoryTypeIndex` was
    exactly the heuristic VMA replaces. `Resources/memory_usage.zig` holds the only remaining
    decision: `.device_local` → `usage = .auto`, `.host_visible` → `.auto` plus `mapped` and
    `host_access_sequential_write`. That last flag permits write-combined memory, so **host-visible
    mappings are write-only — never read back through one**.
  - **Loader resolution is platform-shaped, and the shape is not obvious.** macOS is the only
    platform that resolves the library from `$VULKAN_SDK` or an app bundle, because it is the only
    one with no system Vulkan. On Windows `vulkan-1.dll` lives in System32 courtesy of the driver's
    Vulkan Runtime, and on Linux `libvulkan.so.1` comes from the distro — both are opened by bare
    name and `VULKAN_SDK` is deliberately ignored. The SDK ships no loader on Windows (only the
    `vulkan-1.lib` import library), so there is nothing to point at. Layers are unaffected: the
    loader finds those via the registry or `*_layer.d`. This matches `installPortableAppWindowLinux`,
    which bundles no Vulkan library at all. `DynamicLibrary.zig` exists because Zig 0.16 dropped
    Windows from `std.DynLib`; it delegates to std everywhere else.
  - The app never learns how many frames are in flight *at runtime*: a per-frame resource is **one
    object whose N-fold multiplication is backend-internal** (`RenderContext`'s one
    `PerFrameCommandPool` → N `VkCommandPool`s; one `createDynamicBuffer` handle → N `VkBuffer`s; one
    `writeOffscreenTarget` call → N table elements). The app declares the depth in its config and
    never indexes a slot; the backend picks.
    - A live `setMaxFramesInFlight` is now **impossible by construction**, and that is the trade the
      comptime field makes: the depth is part of every per-frame type, so changing it means different
      types. Changing it back would mean reintroducing a ceiling and runtime slot counts — see the
      frame-pacing bullet for why that machinery was not worth keeping for a build-time decision.
- **`src/runtime/`** — the executable's entry point and main loop.
  - `main.zig` is the actual `pub fn main`; it builds `Runtime(app_desc.config)` from the
    `app` module's `app_desc` (an `Application.Desc { application, config }`) and runs it.
  - `runtime.zig` defines `Runtime(comptime config: Config)`, a comptime-specialized struct that
    owns the fixed-timestep main loop: poll events → update → render → submit → present, gated at
    compile time by which services are enabled. It owns program lifecycle only — no game scene data.
    `context()` is where services are handed to the app; add one there, on `RuntimeServices`, and on
    `Config`.
    - **`init` builds every subsystem straight into `runtime`, and every `errdefer` names
      `runtime.<field>` — never a local.** The backends hold their hash maps and array lists *by
      value*, so the moment a local is copied into `runtime` the two stop sharing state: anything
      allocated through `runtime.graphics` afterwards — by the asset manager, or by the app inside
      `initApplication` — grows maps whose headers the local never sees. Unwinding through the local
      frees the stale headers and leaks the rest. That was real and measured: a failing `onInit` leaked
      seven allocations made inside `ResourceManager` and `TransferContext`, and it is zero now.
      - The old shape had the right *comment* — `graphicsContext()` must come from `runtime.graphics`
        because it is a fat pointer — and the wrong errdefers, which is the easy half to miss.
      - Building as locals and assigning at the end cannot be rescued by adding a second set of
        errdefers: an `errdefer` cannot be cancelled, so both sets would run and double-free.
      - `shutdown.install` takes `&runtime.is_running`, so it has to come *after* the struct assignment.
        It used to come before, against uninitialized memory, and the assignment then overwrote the
        value it had been handed — and there was no `errdefer uninstall`, so a failed init left a signal
        handler pointing at memory `allocator.destroy(runtime)` had just released.
      - The unwind path waits for device idle, matching `deinit`. The app submits nothing during
        `onInit`, but it does create GPU resources and the unwind destroys the device.
    - **`gfx_bootstrap` is a field, not a local.** It owns the dynamic library every Vulkan entry point
      was resolved from, so it must outlive `graphics` and be closed after it — as a local it simply
      went out of scope at the end of `init` and the library stayed open for the process lifetime.
      `deinit` closes it after `graphics.deinit()`; closing it earlier would unload the code behind
      every function pointer still reachable.
  - `AssetManager/` + `assets.zig` — the runtime asset loader and its `core.Assets` adapter. The
    runtime owns it because *where assets live on disk* is a packaging concern: `assets.rootPath`
    resolves `install_options.assets_subpath` against the executable's own directory, so an install
    keeps working after it's copied. Loading is explicit and cached; texture format comes from
    `texture.MetaData.color_space`. Note the manager must be constructed **after** `runtime.* = …`,
    since `graphicsContext()` is a fat pointer into `runtime.graphics`.
    - **Colour textures must declare `color_space: srgb`, not `linear`.** `Swapchain` prefers
      `b8g8r8a8_srgb` and `SceneTarget` inherits the surface format, so both render targets are sRGB.
      A texture declared `linear` loads as `r8g8b8a8_unorm`, which means its sRGB-authored bytes are
      sampled *without* decode and then encoded again on write — every colour is sRGB-encoded twice
      and the image comes out washed out, bright and flat. Declaring `srgb` loads
      `r8g8b8a8_srgb`, so the hardware decodes on sample and re-encodes on write: the round trip is
      exact and blending happens in linear space, which is where it belongs.
    - `linear` is for data that is not colour — normal maps, masks, roughness — where the bytes mean
      what they say and a gamma curve would corrupt them.
    - This is invisible from either side alone: the registry looks reasonable, the swapchain looks
      reasonable, and the result is a plausible image that is merely *wrong*. The sandbox shipped
      every texture as `linear` from the start and nobody noticed until artwork with real mid-tones
      arrived.
  - `Platform/graphics_backend.zig` and `Platform/window_system_backend.zig` select and wrap the
    concrete backend (currently Vulkan / GLFW) behind the same shape the runtime expects.
  - `shutdown.zig` installs a signal handler so `SIGINT` cleanly flips `is_running` and lets `run()`
    exit its loop (this is what the sandbox smoke-test workflow above relies on).
- **`sandbox/build.zig`** — the example's own build, beside the code it builds. Every
  sandbox-specific value lives here and nowhere else: the registry/source paths, the bundle config,
  the `"Sandbox"` name, `SBInstallKind`. If one of those appears under
  `build/`, it is in the wrong file.
- **`sandbox/`** — a concrete `Application` (`sandbox/src/Application.zig`) declaring its own
  `Config` and implementing `onInit`/`onDeinit`/`onUpdate`/`onEvent`/`onRender` (the method set
  `application/reflect.zig` expects — `onInit`/`onDeinit` are required unconditionally,
  `onEvent`/`onRender` only when the corresponding service is enabled). `root.zig` wraps it as
  `app_desc` for the runtime to consume. Game/scene data (camera, batch renderer) lives here, owned
  by the app. The asset *manager* does not: the app names assets by uuid and gets them from
  `ctx.assets()`.
  - **`sandbox/assets/` is the asset tree with `registry.json` at its root**, which is what makes
    the registry's own directory the single anchor for every `source_path` — see `src/assets/`
    below. The five entries are fixtures, and two of them are chosen rather than arbitrary:
    - `test_alpha.png` is RGBA with a left-to-right alpha ramp, so blending is *observable*. The
      other texture is opaque, and against it blended and unblended output are identical.
    - `test_atlas` covers all four frame shapes on purpose — plain, trimmed, rotated, and
      rotated-and-trimmed — because those conventions are ones this engine *picks* rather than
      reads from the format.
    - Every one declares `color_space: srgb`. That is not a default; see `AssetManager` above for
      why `linear` silently washes colour art out, and why `add` echoes the field it wrote.
- **`build.zig`** (root) — the package's build-time API. A downstream `build.zig` doing
  `@import("egg_9")` sees this namespace and **nothing else**, so anything a consumer needs must be
  re-exported here: currently `App`, and an `assets` namespace holding exactly three things —
  `Tools`, `registryCommand`, `assetNames`.
  - **`assets` is declared member by member, not forwarded as a file.** `build/assets/assets.zig`
    also holds `createArtifacts`, `createManifest`, `artifact_names` and `manifest_file_name`, which
    are `pub` only because `install.zig` and `internal/modules.zig` import it by relative path and
    Zig has no friend visibility. A consumer never calls those: `App.install` is what produces
    artifacts, and there is deliberately no separate asset step. Re-exporting the file handed all
    seven downstream; naming three keeps the header's claim true, and the compiler enforces it —
    `assets.createArtifacts` is *"struct 'build.assets' has no member named 'createArtifacts'"*.
  - **Each pipeline helper takes the one tool it uses**, not the `Tools` bundle: `registryCommand`,
    `createManifest` and `assetNames` take the `asset_tool` compile step, `createArtifacts` takes
    the shader compiler. Taking the bundle made every signature declare a dependency on both
    binaries, and made the asset graph look as though it needed the registry tool. `Tools` survives
    as what `Tools.get(dep)` hands a consumer and what `AssetInfo` carries. Modules and artifacts travel the other route —
  `dep.module("egg-9")`, `dep.module("asset")`, `dep.artifact("mr_glsl")`.
  - **The `b` you are handed is the caller's.** An exported function that does `b.path("src/…")` or
    `b.dependency("…")` resolves against the *consumer's* tree and `build.zig.zon`. Engine-owned
    packages must be resolved through the engine's own builder instead — which is why `App` carries
    an `engine_builder: *std.Build` (just `b` in-tree, `dep.builder` for a consumer) and
    `installMoltenVkMacOS` resolves MoltenVK against it. This was found the hard way: while the
    sandbox was a separate package, a dist build panicked with *"no dependency named 'moltenvk' in
    sandbox/build.zig.zon"*. This is also
    why `createModules` stays in `internal/`: its `b.path("src/…")` calls make it uncallable
    cross-package by construction.
- **`build/`** — build-graph helpers, not runtime code, and **engine-only**: anything specific to an
  example app belongs beside that app (see `sandbox/build.zig`).
  - `internal/modules.zig` — builds the module graph and returns `Modules`. It also attaches the
    `batch_vert_shader`/`batch_frag_shader` anonymous imports to `egg-9`, **because that module does
    not compile without them** — completing it anywhere else means handing out a broken module.
    `Modules` carries only fields with readers — `runtime` is deliberately absent, since `App.create`
    resolves it by name the way a consumer would — plus the `shader_compiler` and `asset_tool` that
    the asset pipeline drives.
  - `app/App.zig` — an app *and how it is installed*. Installation isn't a separate concern: every
    input packaging needs (exe, name, asset tree, bundle config) is already a property of the app,
    so `app.install(kind)` is a method rather than a second namespace re-describing the same thing.
    Holding `name` as a field is what stops the executable name, `app_name` and `bundle_name`
    drifting apart. Re-exports the install vocabulary so callers need only this file.
  - `assets/assets.zig` — the asset build graph; `internal/shaders.zig`
    — `compileShader`. `internal/` holds what a downstream consumer would never call directly
    (`createModules` isn't even cross-package callable: its `b.path("src/…")` would resolve against
    the *consumer's* tree).
  - `app/install.zig` — the packaging implementation (plain install, portable, macOS `.app` bundle
    with Info.plist generation and Vulkan SDK/MoltenVK bundling). Imports only `std` and
    `assets.zig`; it must **not** import `App.zig`, or the two become an import cycle.
  - **Every install kind installs `manifest.json`; only the packaged kinds install the artifacts.**
    A `.default` build leaves them in the build cache and names them by absolute path inside the
    manifest, so `zig-out` holds the executable and that one file — nothing else. Copying the whole
    asset tree into `zig-out` bought a dev build nothing, since `createArtifacts` already produces a
    content-addressed `WriteFile` directory that is perfectly good to read from.
    - The manifest still goes in for *every* kind, because otherwise the ordinary
      `zig build sandbox` workflow has nothing to load. This is the *only* place assets get built;
      `sandbox/build.zig` does not install an asset directory of its own, and shouldn't — a second
      `createArtifacts` call would build a parallel graph writing the same content to a different
      path.
    - **The split into `installAssetManifest` and `installAssetTree` is what makes the sentence
      above checkable from the call sites.** It was one `installAssets(…, kind)` called identically
      from all three, with the `if (!packaged) return;` buried inside — so the only way to learn
      that a dev build copies nothing was to open a function named for the broader job.
    - **Asset *sources* are not installed, for any kind**, and there is no `artifacts/` level
      either — that level existed only to separate built artifacts from the installed `src/` tree,
      so it went when `src/` did. Sources were groundwork for hot-reload, which does not exist;
      nothing at runtime ever read them, and carrying them cost an `AssetInfo` field, a
      `strip_sources` parameter, an `assets.sourceTree` helper and the `kind` argument to
      `installPortableAppWindowLinux`. Putting them back is one `addInstallDirectory` when something
      wants them.
    - **The absolute paths are in the manifest, not in the binary.** `assetsSubpath` is still the
      single definition of where artifacts sit relative to the installed executable, handed to the
      runtime as an `install_options` **string** — still never an `addOptionPath`. That was the
      obvious alternative and it loses twice: it bakes a cache path into the *executable*, and it
      makes every asset edit relink it. Rewriting a JSON file instead costs nothing, and
      `AssetManager.resolve` already passed absolute paths through untouched, so the runtime needed
      no change at all.
    - What a `.default` build gives up is relocatability: copy `zig-out` elsewhere, or let the cache
      be collected, and it stops finding its assets. That is correct for a dev build and is exactly
      what `.portable` exists to be the opposite of.
- **`src/assets/`** (module `asset`) — the asset vocabulary and both file formats, in two layers
  split by whether a thing needs an asset's *identity*.
  - **`src/assets/format/` is pure `std` and no file in it may ever gain a named import.** That is
    load-bearing, not stylistic — `build/assets/assets.zig` and `build/internal/shaders.zig`
    `@import` these files by relative path, and build.zig's own compilation can resolve nothing but
    `std`: a named module cannot be injected into it, because modules only exist once `build()`
    runs. The invariant is what lets the build graph *share* `Kind`, `MetaData`, `AssetSpec` and the
    artifact-path scheme instead of re-implementing them. Check with
    `grep -rn '@import("' src/assets/format/ | grep -v '\.zig")'` — it must report nothing but `std`.
    Formats only: *producing* artifacts is not here — see `build/assets/assets.zig`.
  - **Everything above `format/` — `Uuid`, the handles, `Registry`, `Manifest` — imports `utils`,
    so the build graph cannot see it at all.** It reaches those through `asset_tool` instead; see
    `src/tools/asset_tool/`. The directory split is what makes the purity rule checkable with one
    grep rather than being a claim about a file list.
  - **`Uuid(tag)` lives in `utils`, not here** — reversed from the original placement, and worth the
    note because the old rationale ("`asset` is its only consumer, and `utils` is a named module")
    reads convincingly. The first half stopped being true once serialized entities needed the same
    generic; reaching it as `@import("asset").Uuid` would have been backwards layering. The second
    half is a real obstacle, not an argument: gaining `@import("utils")` is exactly what put
    `Registry`/`Manifest` out of the build's reach, and `asset_tool` is the answer to it. The
    alternative considered was relative-importing `src/utils/uuid.zig` from build scripts, which
    works — but only by moving the "must never gain a named import" constraint onto that file
    forever, where nobody would expect it.
  - `Kind` (texture/shader); `Uuid` (a kind-less asset id, what the file format stores) and the
    kind-typed `Handle`/`TextureHandle`/`ShaderHandle` built from it (`Handle.fromUuid`), which
    exist for type safety at *use* sites rather than in the file format; per-kind `MetaData`
    (`shader.zig`: stage/entry_point; `texture.zig`: color_space) — plain data only, the
    compiler is external, invoked by the build.
  - `registry.zig` — `Registry`/`Registry.Entry`, the one definition of what a registry entry is.
    **There is no separate `JsonEntry` and no hand-written serialization anywhere in this module**:
    `MetaData` is a `union(Kind)`, which `std.json` reflects over in both directions, and `Uuid`
    carries `jsonStringify`/`jsonParse` hooks. Reading is `std.json.parseFromSliceLeaky([]Entry, …)`; writing is
    `std.json.Stringify.value(…)`. Struct field names *are* the JSON keys — renaming a field
    renames the key, and `test "registry round-trips through json byte-for-byte"` fails if the two
    ever disagree. Adding a metadata field therefore needs no serialization code at all.
  - Because `kind` is `metadata`'s active tag rather than a sibling field, a kind that disagrees
    with its metadata is unrepresentable. Don't reintroduce a `kind` field. Likewise there is no
    `artifact_path` — that's derived from kind + `source_path` and belongs to the manifest only.
  - Compiler inputs that aren't authored in the registry (the target environment, the optimize
    mode) are decided by `build/internal/shaders.zig`, deliberately *not* `MetaData` fields, so they can't
    leak into `registry.json`.
  - `atlas.zig` — the sprite-atlas layout format, which is **Aseprite/TexturePacker JSON, adopted
    rather than invented**. Aseprite, TexturePacker, Free Texture Packer, Phaser and PixiJS all
    speak it, so an artist's export drops in with no translation layer, and it is JSON so `std.json`
    derives it like everything else here. Field names are the format's spelling — `spriteSourceSize`,
    `sourceSize` — which is why they are camelCase in Zig; renaming one would rename a key we do not
    own. `ignore_unknown_fields` carries `meta.frameTags` and per-frame `duration` over: animation
    metadata already in the files, waiting for a consumer.
    - **An atlas is one asset that owns its page**, not a texture plus a layout referencing it.
      `meta.image` names the page relative to the layout's own directory (the rule Spine documents),
      so one registry entry installs two artifacts and `Manifest.Entry` still carries one
      `artifact_path`. The alternative has no referential integrity — a bare uuid the registry never
      validates — leaves the page separately addressable as a sprite, needs two names and two loads
      for one lifetime, and breaks under a future packer where the page is a build *output*.
      Godot's `AtlasTexture` and Unity's Sprite sub-assets do model each region as its own asset, but
      they generate those from an editor; a hand-authored central registry cannot.
    - **`rotated` does not record its direction.** Clockwise versus counter-clockwise is an exporter
      setting with no JSON field, so clockwise is a convention *we pick*. `frame.w/h` are the
      **unrotated** dimensions, so a rotated frame occupies `h × w` in the page — that much follows
      from TexturePacker's own example, where a rotated frame's `frame` matches its
      `spriteSourceSize` rather than being transposed. Both halves are pinned by tests that were
      checked to fail when inverted, not merely to pass.
  - `registry.json` is the **source of truth**: hand-authorable, committed, and edited by
    `asset_tool add`/`remove` rather than declared anywhere else.
  - **`Registry.parse` rejects unknown fields**, which makes removing a `MetaData` field a breaking
    change with no migration path: every existing `registry.json` carrying it fails with
    `UnknownField` until edited. Found the honest way — dropping `texture.usage` broke seven tests
    whose inline fixtures still had it. Strictness is still right, because it catches `"color_spce"`,
    but a field removal has to carry the data edit in the same commit.
  - **`texture.usage` was removed for being read by *nothing*** — not the build, not the runtime, and
    `.normal`/`.data` were never constructed. That is a different case from `shader.stage`, which
    the build genuinely reads and which rides into `manifest.json` as the accepted cost of one
    shared `MetaData` union (see `manifest.zig`'s header). `color_space` is the field that survived
    because it has a real reader: `AssetManager` picks `r8g8b8a8_srgb` versus `_unorm` from it, and
    it is the one the sRGB trap above is about. Putting `usage` back when compression lands is one
    field plus a generated flag — removing it cost no capability.
  - **The registry is tool-authored, not build-declared, and that reversed an earlier design.**
    `sandbox/build.zig` used to hold a `[_]assets.AssetSpec` slice that `Registry.sync` reconciled
    into the file, driven by `zig build update-registry`. It worked, and it cost: a generated
    declaration `WriteFile`, a cached sync `Run`, a `std.Build.Step.UpdateSourceFiles` step, prune
    semantics for entries the slice omitted, and two descriptions of the same assets that a command
    had to keep agreeing. All of that to do what `add` does in one call.
    - The deciding argument is not the machinery, it is the **interface count**: an editor will want
      to add assets too, and it is not going to edit a Zig build script. One tool that owns the
      registry serves the build, the command line and a future editor identically.
    - What the declarative form had going for it, and what was given up: a fresh checkout could
      reconstruct the whole registry from Zig, and asset metadata was type-checked at compile time.
      The second half is recovered — `add`'s flags are generated from `MetaData` and converted
      against the real types, so a bad value is rejected at the point of entry instead of compiling
      and loading wrong.
  - **One anchor for every asset path: the directory `registry.json` lives in.** Both the path you
    type and the path stored are relative to it, with no cwd fallback and no second convention. The
    restriction is the point — **the path you type is the path stored, verbatim**, so there is no
    relativization, no `std.fs.path.relative`, and nothing that can disagree with itself.
    - That is why the asset tree sits *beside* `registry.json` (`sandbox/assets/{registry.json,
      textures/, shaders/, atlases/}`) rather than under a `src/` level. The alternative was
      prefixing every `source_path` with `src/`; moving the tree instead left the committed registry
      byte-identical.
    - It also removed `AssetInfo`'s `root`/`source_root_path` pair, which this file used to list as
      a known hazard: both are `dirname(registry_path)` now, so `AssetInfo` carries `registry_path`
      and nothing else about paths, and `--source-root` never had to exist on the tool.
    - The cost is real but small: `--texture=textures/hero.png` is anchor-relative, so it will not
      tab-complete from the repo root.
  - **Cross-asset references: the format already allows them; `source_path` must not become a
    union.** `Uuid` carries `jsonStringify`/`jsonParse` hooks and `MetaData` is a `union(Kind)` that
    `std.json` derives, so any kind can declare a reference field with no change to `Entry`,
    `Registry` or `Manifest`. That is why deferring this is not a one-way door.
    - A reference is **additive to** `source_path`, never an alternative: every plausible case keeps
      a file of its own — an atlas referencing a texture still has its layout, a material still has a
      material file — so a `union { path, uuid }` would force one out. Godot stores both, keeping the
      path alongside the UID as a fallback.
    - **Registry uuids are authoring identity; manifest paths are what ships.** Godot reached the
      same split independently: its UIDs "only support in-editor referencing… when a game is
      exported, UID paths become invalid, meaning the only out of the box option is file paths."
      A reference therefore belongs on the registry side.
    - **Prefer ownership to reference.** An atlas owns its page; a font should own its page for the
      same reasons (see `atlas.zig` above for the four). A reference is right only when two entries
      genuinely *share* a third — several materials and one normal map is the canonical case, and
      nothing on the priority list is one.
    - What is missing is **validation, not expressiveness**: `validate` checks only duplicate names
      and uuids. When the first reference arrives, declare it with the **kind-typed handles that
      already exist** (`TextureHandle` is `Uuid(.texture_asset)`, hooks included) rather than a bare
      `Uuid`, so validation derives the expected kind from the field's type instead of being told —
      then extend `validate` to check it resolves, is the right kind, and forms no cycle.
  - `manifest.zig` — `Manifest`/`Manifest.Entry`, generated from a `Registry` by `fromRegistry`
    and never hand-authored. The `shaders/<name>.spv` / `textures/<name>` / `atlases/<name>` scheme
    lives in `format/artifact_path.zig` (`artifactPath`) — **the single definition**, called both
    when writing `manifest.json` and when deciding where the build writes artifacts, so the two
    cannot drift. It sits in `format/` rather than here because the build needs it and cannot import
    this file.
    - `atlasPagePath` is in the same file for the same reason, and because the rule it encodes —
      the page image sits beside its layout, named by `meta.image` — has three callers that must
      agree: the build copying the page beside the layout artifact, the build resolving the page's
      *source*, and `AssetManager` deriving the page from `Entry.artifact_path` at load time. It was
      written out twice before, in the build and in the loader.
    - **`fromRegistry` takes an `artifact_root: ?[]const u8`**, and that is what lets a default
      build install `manifest.json` without the artifacts beside it: `null` leaves paths relative
      for a packaged build, a root makes them absolute into the build cache. The join lives here
      rather than in `asset_tool` so path construction stays beside `artifactPath` where it is
      tested, and the tool contributes no path code of its own. A common prefix cannot disturb the
      sort by `artifact_path`.
  - **`Registry.deinit` and `Manifest.deinit` have no callers and stay anyway.** Every consumer
    passes an arena, exactly as `parse` instructs, so neither is reachable — but both are correct
    with a gpa, and deleting them would make these types arena-only by omission rather than by
    design. Recorded so they are not re-deleted as dead.
  - **Any write rewrites every entry through the *current* `MetaData`.** `Registry.write` stringifies
    the whole slice, so adding a metadata field and then running any `asset_tool` command migrates
    the entire file to include it at its default. That is the behaviour you want for a schema
    change, and it also means you cannot try a temporary field out without dirtying
    `registry.json` — `git checkout` it afterwards.
  - **`utils.Uuid`'s `uuid_tag` is unread and must not be removed.** It is the only thing that *uses*
    the `tag` parameter, and without a use the compiler rejects the parameter — taking with it the
    distinct types that stop a `ShaderHandle` being passed where a `TextureHandle` belongs.
  - **The manifest must never carry authoring identity**, and `test "the manifest carries nothing
    the runtime does not read"` pins the three that matter. One field does ride along that nothing
    at runtime reads — `shader.MetaData.stage`, which exists for the compiler — because
    `Registry.Entry` and `Manifest.Entry` share one `MetaData` union. Splitting them would cost a
    second union, a conversion and a per-kind switch, which is the "second shape to drift" the
    single union exists to prevent, so the sharing stays and this is recorded rather than fixed.
  - `Entry` is `{ artifact_path, metadata }` —
    no `uuid` (that is the map key), and no `name` or `source_path`. Those are *authoring*
    concepts: a name exists so developers can write `asset_names.test_texture` instead of a uuid,
    and that file is generated from the **registry**. Neither appears in the JSON either. Don't
    reintroduce them without a runtime consumer; `test "the manifest carries nothing the runtime
    does not read"` fails if you do.
  - `entries` is an `AutoArrayHashMapUnmanaged(Handle, Entry)` keyed by the **kind-tagged**
    handle, so a hit on `.{ .texture = h }` can only be an entry whose metadata tag is `.texture` —
    the key is derived *from* that tag when the manifest is built. Wrong-kind lookups miss instead
    of needing a runtime check, which is why the asset manager has no `AssetKindMismatch` error and
    no index of its own. `ArrayHashMap` (not `AutoHashMap`) because insertion order keeps `write`
    deterministic.
  - Serialization: `Entry` is still fully derived in both directions. Only the **container**
    hand-writes anything — the uuid-as-key — and it does so *reflectively* over `Entry`'s fields
    (`inline for (@typeInfo(Entry).@"struct".fields)`), so adding a field still needs no
    serialization change and there is no second shape to drift. `parse` uses
    `ignore_unknown_fields` so an element may carry the `uuid` key `Entry` lacks.
  - One `manifest.json` *shape* for every install kind — there is nothing in it to strip. What
    differs is only how its paths read: absolute into the build cache for `.default`, relative for
    the packaged kinds. See `install.zig` above for why.
- **Shader compilation** — `mr_glsl` (a pinned URL dep) is the one GLSL→SPIR-V compiler, used by
  both the asset pipeline and the engine's internal `batch.vert`/`batch.frag`. It builds glslang and
  SPIRV-Tools from source, so `zig build` needs no Vulkan SDK installed. It has no runtime role,
  but it **is** installed: `std.Build.Dependency.artifact` only searches a dependency's *install*
  steps, so an artifact that is never installed is invisible downstream. That is what makes
  `assets.Tools.get(dep)` possible. The cost is a compiler binary in `zig-out/bin/` even for a dist
  build — outside the `.app` bundle, so it isn't shipped with the app itself.
  - `build/internal/shaders.zig:compileShader` is the **single** place shader flags are decided, and both
    callers go through it. They used to disagree: engine shaders were built `--target Vulkan-1.3`
    (SPIR-V 1.6) while asset shaders ran a different compiler entirely and silently got its Vulkan
    1.0 default.
  - It has to stay a separate executable. build.zig's own binary is linked before `build()` runs,
    so no restructuring lets a linked-in compiler be called from a build script or from a custom
    `Step`'s `make`.
- **`build/assets/`** — the build-graph side, and the payoff for the pure-std invariant:
  `assets.zig` `@import`s `../../src/assets/format/format.zig` by relative path and uses
  `Kind`/`MetaData`/`AssetSpec`/`artifactPath` directly. It holds no copy of the entry shape and no
  second artifact-path scheme.
  - **It reads `registry.json` as `[]AssetSpec`, with `ignore_unknown_fields`.** `AssetSpec` is
    precisely a `Registry.Entry` minus its `uuid`, so that one option drops the key the build has no
    type for and the build gets a *typed* view of the file while never handling an identity. That is
    what keeps `src/utils/uuid.zig` an ordinary file with no purity constraint on it. The
    alternative — a build-local struct mirroring `Entry` — is the second shape this whole
    arrangement exists to avoid.
  - **`manifest.json` and `asset_names.zig` are `Run` outputs of `asset_tool`, not configure-time
    strings.** They have to be, because both need uuids. The side benefit is the caching: each is
    hashed on `registry.json`'s *contents* plus the tool binary, so they regenerate only on a real
    change. Before, both were re-rendered on every configure, `registry.json` was read from disk
    twice per configure (`assetNames` and `createArtifacts` each called `readRegistry`), and each
    atlas layout twice.
  - **`createArtifacts` must not put `manifest.json` in the merged directory.** A `.default` build
    names those artifacts by that directory's absolute path, and a `WriteFile` directory's path *is*
    a digest of its contents — a manifest living inside it would change the hash it is trying to
    name. `createManifest` is a separate step, installed as a single file.
  - **`addDirectoryArg`/`addPrefixedDirectoryArg` hash the resolved path *string*, never the
    directory's contents** (`Run.zig` `.decorated_directory` does `man.hash.addBytes(resolved_arg)`
    with no `addFilePath`). Passing `createArtifacts`' directory as `--artifact-root` is safe only
    because a `WriteFile` directory's path already is its content digest. Pointing a `Run` at a
    *source* tree the same way compiles, looks right, and silently never re-runs.
  - The tool resolves a relative `--artifact-root` against its own working directory, because the
    build system renders a `Run` path argument relative to the child's cwd whenever the cache root
    is relative — which it is by default (`.zig-cache`). Without that the manifest ships paths like
    `./.zig-cache/o/…`, which the runtime would join onto the installed asset directory.
  - `Tools.get(dep)` is the consumer-facing accessor: given an egg-9 `*Dependency` it returns the
    build tools the asset pipeline needs, so a downstream build.zig never has to know which
    artifacts exist or what they're named.
  - `assetNames` renders a Zig file of kind-typed handle constants
    (`pub const test_texture: asset.TextureHandle = .fromInt(0x…);`) and returns it as a
    `LazyPath`; the sandbox adds it as the `asset_names` anonymous import (`sandbox/build.zig`), so
    renaming or deleting an asset breaks the build instead of failing at run time. Kind-typed rather
    than the `Handle` union, so names pass straight into `Assets.texture`/`shaderCode` and using a
    shader name where a texture is wanted is a compile error. Lives here, **not** in `src/assets/`:
    nothing at runtime consumes it, unlike the registry and manifest formats. The generated file
    does `@import("asset")`, so the caller must supply that import — it is not inherited.
  - `addArtifacts` uses **plain build primitives, one per entry**: a shader is an
    `addRunArtifact` of the compiler, a texture is an `addCopyFile` of the source. Both are cached
    per-artifact by the build system itself, so editing one shader recompiles that shader and
    nothing else. Resist wrapping these in a shared "create one artifact" routine — `Step.make`
    does no caching of its own (it just calls `makeFn`), so a custom step would mean hand-rolling
    a `Cache.Manifest` to get back what `Run` and `WriteFile` already do. `registry.json` is never
    an input to any artifact step, so editing one entry can't invalidate another's cache.
  - **`registryCommand` is the one step with side effects, and the one with nothing to cache.**
    `zig build asset-reg -- …` is a `Run` of the tool with `has_side_effects = true`: it writes a
    committed source file, so it must execute every time, and the flag is also what makes stdio
    `.inherit` so `list` and `add`'s echo reach the terminal. That is the opposite call from the
    `manifest` and `names` runs beside it, which are pure functions of `registry.json` and are
    cached — the difference being that an imperative command's output *is* its side effect.
    - **The `--` is forced, not a style choice.** `build_runner.zig` fills `b.args` only from its
      `--` branch and then breaks out of the arg loop; anything else on the line is read as a step
      name or rejected as an unknown build option. So `zig build asset-reg add --texture=…` fails
      twice over, and no amount of step naming fixes it. Same shape as `zig build run -- args`.
    - The user's arguments go first so the subcommand stays the first one the tool sees;
      `--registry=` is appended after, which is safe because clap does not care about flag order.
    - The step depends only on the tool compiling, so it does not drag in the app build.
- **`src/tools/asset_tool/`** — the pipeline's build-time executable. Everything that touches
  `registry.json`, plus the two generators that need an asset's uuid.
  - `add`, `set`, `remove` and `list` **are** meant to be typed, through `zig build asset-reg -- …`.
    `manifest` and `names` are not — each is driven by a cached `Run` in `build/assets/assets.zig`.
  - **`set` exists so correcting a field does not re-mint the uuid.** The alternative is `remove`
    then `add`, which gives the same asset a new identity and churns every constant in the generated
    `asset_names.zig` for a one-field fix. `Registry.find` already returns `?*Entry`, so the whole
    command is find, overwrite, write.
    - **A field whose flag is absent keeps its current value**, rather than reverting to the struct
      default — `args.metaDataPatch` versus `metaDataFor`, which differ only in whether they start
      from the existing metadata or from defaults. Rebuilding from defaults would make
      `set --name=post --stage=fragment` silently reset `entry_point` to `"main"`, which is the
      exact trap the `add` echo exists to surface. Both are one `metaDataWith` with an optional `current`,
      so the two cannot drift.
    - `--source-path` moves an asset that has moved on disk, keeping its identity. Validated through
      the same `ops.requireSource` as `add`, so the anchor rule holds.
  - **`--registry` is optional on every subcommand**, falling back to the nearest `registry.json` at
    or above the working directory (`ops.resolveRegistryPath`). The build step always passes it, so
    this matters only for the installed binary — but it is what makes that binary self-sufficient
    rather than failing on a missing flag, and running it from inside the asset tree is the one way
    to get shell completion on the anchor-relative paths it stores. Upward rather than a downward
    scan: it cannot pick the wrong registry when a project has several.
  - **`ops.zig` is the one write path**, exposed as the `asset_ops` module. Everything that reads or
    writes `registry.json`, validates a source path or prints an entry lives there, so `main.zig` is
    argument parsing and nothing else. `ops.add` takes an already-built `asset.MetaData` union, so
    it is not generic over `Kind` and the per-kind `inline for` stays in the collecting code.
    - A **module** rather than a plain sibling file, and the reason survives having one front end:
      it gets its **own test step** in `build.zig`. A module's tests are not collected by a root
      that merely imports it, so `asset_tool`'s step does not reach them — easy to miss, because the
      test binary builds and passes either way.
    - It briefly had a second consumer, an interactive `asset_prompt` binary. That was deleted: its
      prompt loop carried a second `inline for` over `MetaData`'s fields with its own per-type
      switch, paralleling `args.zig:parseValue`, so a metadata field of a new type meant editing two
      reflective surfaces. Two shapes over one struct is the thing this module layout exists to
      avoid, and `add` is only two flags anyway.
  - **`add`'s flags are generated from the formats, not written out** (`args.zig`): one per `Kind`
    tag naming a source path, and one per metadata field across every kind. A field with a default
    is optional; one without is **required**, which is what makes `--stage` required for a shader
    with no per-kind code anywhere. This keeps "adding a metadata field needs no code" true of the
    CLI as well as of the file format, and an unsupported field *type* is a `@compileError` rather
    than a silent omission.
    - Conversion is ours rather than `clap.parsers.enumeration`: using clap's would mean generating
      a `value_parsers` struct with per-field placeholder names via `@Type`, and it reports a bare
      `NameNotPartOfEnum` without saying which flag was wrong. Parsing every value as `<str>` and
      converting afterwards keeps the generated usage trivial and lets the error name the flag and
      list the valid tags.
    - Two mechanical traps, both found the hard way. `clap.parsers.string` yields `[]const u8`,
      dropping the sentinel `shader.MetaData.entry_point: [:0]const u8` needs, so that case must
      `dupeZ`. And the field-name → flag-name helper has to stash its array in a container-level
      const; returning `&out` from a comptime block is *"function called at runtime cannot return
      value at comptime"*.
  - **`ops.echoEntry` and `args.parseValue` must accept the same field types.** `parseValue` took
    `bool` and `int` while `echoEntry` formatted everything non-enum with `{s}`, so the
    `generate_mipmaps: bool` that `format/texture.zig` anticipates was a build break waiting to
    happen — confirmed by uncommenting it and getting
    *"invalid format string 's' for type 'bool'"*. Both now `@compileError` on an unknown type
    rather than one silently diverging from the other.
  - **stdout is written with `writerStreaming`, never `writer`.** `std.Io.File.writer` initialises
    in *positional* mode — the returned value carries `pos = 0` and writes via
    `fileWritePositional` — so every freshly created writer starts at byte offset 0 of the target.
    Against a terminal that is invisible; with stdout redirected it is data loss, and it was real:
    `asset-reg -- list > out.txt` wrote only the last line it printed, over the stale tail of a
    longer earlier one. Streaming appends at the shared file offset, which is the only correct mode
    for a stdio stream. `echoEntry` and `listAssets` additionally take one writer and flush once
    rather than per line.
  - **`add` prints the whole entry it wrote**, every metadata field included. The point is the
    defaults: `color_space` defaults to `.linear`, which is right for data and wrong for colour art,
    and shipping colour as linear is a mistake that already went unnoticed here for a long time (see
    `AssetManager` above). Echoing what was written is what makes an unintended default visible, and
    it needs no per-field special case. The alternative — requiring `--color-space` for the colour
    kinds — would have put one exception into an otherwise fully reflective flag rule.
  - A **default asset name** is derived from the source path when `--name` is omitted
    (`format/spec.zig:nameFromSourcePath`): for a shader the basename with dots replaced, because
    `triangle.vert` and `triangle.frag` differ only by extension; for anything else the basename
    minus its extension. It reproduces four of the five names already in the sandbox registry, and
    the fifth is why `--name` exists.
  - **`zig-clap` does the tokenizing**, as a host-tool dependency only — nothing at runtime uses it.
    It needs its own host-targeted module instance for the same reason `asset` and `utils` do, below.
  - **Why an executable and not a custom `Step`.** A custom step cannot import `asset` either —
    build.zig's own compilation resolves nothing but `std` — so it would mean manipulating
    `registry.json` and `manifest.json` at the `std.json.Value` level: the schema as string literals
    in build code, a second writer of the manifest format beside the reflective one in
    `manifest.zig`, and a hand-rolled `std.Build.Cache.Manifest` to recover the caching `Run` gives
    away. Roughly 150 lines restating what `registry.zig`/`manifest.zig` already define as types and
    pin with a byte-for-byte round-trip test — and a rename on either side would break silently,
    with no compile error and no test watching. This is the same reasoning that keeps `mr_glsl` a
    separate binary.
  - **Its `asset` and `utils` are private host-targeted instances**, built beside it with
    `b.createModule` — never a second `b.addModule("asset", …)`, which would overwrite the public
    entry a downstream consumer resolves. A `Module` carries its own `resolved_target` and emits a
    per-module `-target`, and **nothing checks that an imported module's target matches the
    compilation's root**: handing this host tool the app-targeted `asset` module does not fail, it
    miscompiles quietly (LLVM "not a recognized processor/feature" warnings, wrong codegen). It only
    bites on a real cross-compile, because a native `standardTargetOptions` query emits nothing.
    - Untargeted modules would inherit correctly from whichever root imports them, which is the
      tidier fix and does not work here: `addTest` panics on a root module without a known target,
      and `asset`/`utils` both have test steps. So the public pair keeps `.target` and the tool gets
      its own. The duplicate compilation is the price.
  - Installed, for the same reason `mr_glsl` is: `Dependency.artifact` only searches install steps,
    so an artifact that is never installed is invisible downstream. That is what makes
    `assets.Tools.get(dep)` able to hand a consumer both tools.

### Design principles

- Ownership stays explicit; no hidden global state, no engine-wide scene graph.
- `Runtime` owns the main loop and layer orchestration only; scene/game data belongs to the
  game/layer that uses it (e.g. a future `SceneRenderer`), not the runtime or engine core.
- Subsystems may keep their own subsystem-local data stores instead of a central ECS.
- It's fine to shape an API for future expansion, but unsupported cases must stay explicit (prefer a
  compile-time failure over an API that implies support the implementation doesn't have yet).
- **A test that passes is not a test that works. Check it fails when inverted.** Two in the engine
  could not fail, and both carried comments claiming to pin exactly the thing they could not see:
  - `"draws do not survive the frame that recorded them"` called `reset()` directly, while the
    behaviour it documented was `render`'s `defer self.reset()`. Deleting that `defer` left all 68
    tests green. It drives `render`'s *error* path now, through a `Frame` that refuses to vend a
    command buffer — no device needed, because everything before the first fallible call is
    device-free.
  - `"a sub-rect does not shrink a quad's bounds"` asserted a property `quadBounds` cannot violate:
    its only parameter is a `Transform2D`, so there is no `source` to consult. It was replaced by the
    coverage actually missing — that the bound is *tight* — because the containment test beside it is
    one-sided and a `quadBounds` returning ±1e9 satisfied the whole file.

  The shape to watch for: a test whose assertion restates the implementation in different arithmetic,
  or that reaches past the function named in its own comment to the helper underneath. Both pass
  forever and neither is load-bearing. `src/assets/atlas.zig`'s rotation tests were written this way
  deliberately — "checked to fail when inverted, not merely to pass" — and that is the standard.
- **"No callers" is not the test for dead code.** This is a game engine: it uses one corner of each
  vocabulary today and says nothing about the rest. `Format.Color`'s 220 variants, `BlendFactor`,
  `CompareOp`, `IndexType.u16`, `Filter.nearest`, `BlendState.additive`, the uniform/storage buffer
  bindings, the integer clear values — the backend implements every one, and `.nearest` is what pixel
  art needs the day someone draws some. A switch arm that works is an arm nobody has needed yet.
  Before deleting, ask the three questions that actually separate the cases:
  - Would a consumer of this interface plausibly reach for it, and does the backend honour it? **Keep.**
    Deleting makes the engine narrower, not cleaner.
  - Is it residue of a shape that was removed, or a second way to say something the interface already
    says? **Delete** — `ShaderConstants.DataType` duplicated `VertexDataType`;
    `RenderPass.DepthStencilUsage` duplicated `Format`'s own tag set; `TransferContext.uploadBuffer`
    was a second write path that skipped the validation the live one does.
  - Does it have no caller because its *shape* is wrong, or because it is unreachable by accident?
    **Fix.** `Target.attachmentUsage` had no caller and `RenderPass` had a latent stencil bug;
    `Target.sampled` was stored unread and `writeOffscreenTarget` was missing a check;
    `resizeSurface` had no caller because nobody had run Wayland.
  Two further traps, both hit during the sweep that produced these rules: `Graphics.Write` looked dead
  and backs the write store, which is generic over buffers and textures, so the kind-neutral name is
  the right one; and a symmetric pair of conversions is worth keeping whole even when one half is
  unused — the typed `toVulkanColor(.b8g8r8a8_srgb)` exists because the generic cannot infer an enum
  literal.
- Naming: `Graphics` for backend-neutral concepts, `Frame`/`CommandBuffer` for frame-scoped
  recording (the old `Renderer` is retired),
  concrete backend names only where a concept is genuinely backend-specific, `*_integration` for
  modules bridging two concrete implementations. `root.zig` is reserved for the root of an actual
  build module, not just a directory's re-export file.
- **`on*` is the callback convention, not a synonym for "render-ish".** It is reserved for the
  methods `core/application/reflect.zig` invokes on an app — `onInit`/`onUpdate`/`onEvent`/`onRender`
  — where the prefix is the signal that something *else* drives the call. A method the app calls
  itself is named for what it does: `BatchRenderer.render`, `FullscreenPass.render`. Both were
  `onRender` and neither was ever a callback, which made `onRender` mean two different things
  depending on the receiver.
- **Don't spend a word twice.** `submit`/`Submission` means *queue* submission in this engine
  (`Queue.submit`, `SubmissionTicket`, `SubmissionState`), so `BatchRenderer`'s per-frame quad
  records are `Draw`/`draws` and the verb is `draw` — which is also the established immediate-mode
  verb (LÖVE, Raylib, Dear ImGui all defer rather than drawing at the call). The same rule retired
  `Appearance` for the grouped per-quad payload: it holds `transform`, and "appearance" claims the
  thing is only about looks. `QuadData` is duller and true.
- File and struct casing: **PascalCase** for types and for files whose struct has fields/members
  (`App.zig`, `Manager.zig`); **snake_case** for files and structs that act as namespaces
  (`modules.zig`, `install.zig`, `assets.zig`, `shaders.zig`). A quick check: if the file has
  top-level fields, it is a type.
- Avoid scene-graph complexity in the core for now.
- `Runtime.fixed_time_step` must be built with `fromNanoseconds`, not `fromSeconds(1 / 60)`: both
  operands there are comptime integers, so that expression is `0`. It was, for a while — `onUpdate`
  saw a zero delta and the loop never limited its rate.

Architecture decisions worth preserving across refactors are recorded **in this file**, beside the
thing they constrain — the rationale bullets under each module above are that record. Read them
before changing renderer/graphics boundaries, resource ownership, or the app loop/threading model,
and add to them when a decision is made rather than leaving the reasoning in a commit message.

The pattern those bullets follow, and the reason they are worth the words: state what the code does,
then what the obvious alternative was and why it loses. A rule without its rationale gets
"simplified" away by the next person who cannot see what it was protecting against — which is how
`BatchRenderer`'s caller-owned depth target survived as long as it did.

### Known build-system hazards

Ways this build graph breaks under a plausible future edit, recorded because none of them is a
compile error: some are invariants a copied line silently violates, one is an unfixed coupling.

- **The runtime module is a template, and `App.create` clones it — the clone must stay faithful.**
  It used to `addImport("app", …)` onto the shared module, so a second app in one graph rebound
  `"app"` for both; measured before the fix, the *first* app's binding pointed at the *second* app's
  module. The clone copies `root_source_file`, `target`, `optimize` and the import table, which is
  everything the template sets today. `Module.CreateOptions` has eighteen more fields — `link_libc`,
  `single_threaded`, `strip`, `sanitize_thread`, … — so adding one to the template without adding it
  to the clone means the app silently builds with the default. This is the remaining hazard, smaller
  than the one it replaced: a wrong-codegen risk on a future edit rather than a silent clobber today.
  - Cloning rather than rebuilding by name is forced: seven of the eight imports are `addModule`'d in
    the engine and live in `engine_builder.modules`, but `zigimg` belongs to the zigimg
    *dependency's* builder and is not registered there. Copying `import_table` is the only route
    that gets all of them, and it needs nothing a consumer lacks.
- **The app's target and optimize mode come off `exe.root_module`, not from fields beside it.**
  `App` carried a `target` and `AssetInfo` an `optimize`, each a second copy of what the executable
  was actually built for — so shaders could be compiled `--debug` against a `ReleaseFast` binary,
  and a macOS bundle could have been wrapped around a Linux executable. Both are now read through
  the exe, which also makes `install.zig`'s configure-time platform check and
  `vulkan/Loader.zig`'s compile-time `builtin.os.tag` the same value by construction.
- **Build tools must be host-targeted.** `mr_glsl`, `asset_tool` and vulkan-zig's generator are
  built with `b.graph.host`, not the app's `target`. They *run* during the build, so targeting the app's
  platform makes every cross-compile fail with "unable to execute binaries from the target" before
  any of your own code is compiled. This is easy to reintroduce by copying the surrounding
  `.target = target` lines.
- **Building without installing doesn't compile.** `addInstallApp` is the only thing that provides
  the `install_options` module, and two runtime files import it: `src/runtime/assets.zig` for
  `assets_subpath`, and `src/runtime/Platform/graphics_backend.zig` for `portable`/`dist`, which
  decide how `vulkan/Loader.zig` finds a Vulkan library on macOS. An exe built without an install
  step therefore fails from inside the engine, and nothing in the type system says they are coupled.

## Next priorities

Done, kept for the rationale: asset tooling split into registry/manifest, with the pure-std
`src/assets/format/` shared by the build graph and everything uuid-shaped behind the `asset_tool`
executable; the registry authored *through* that tool (`zig build asset-reg -- add …`) rather than
declared in `build.zig`, with one path anchor and reflective flags; `Uuid(tag)` moved to `utils` for
serialized entities; a `.default` build that installs `manifest.json` alone and leaves its artifacts
in the cache; the runtime asset loader
(`src/runtime/AssetManager/`, reached via `ctx.assets()`); and the explicit graphics API —
`Frame`/`CommandBuffer` replacing `Renderer`, offscreen and depth targets, VMA,
a transfer queue with per-resource residency, `SceneTarget`/`FullscreenPass` ownership, and
per-frame dynamic buffers. Also done: depth sorting in `BatchRenderer` (always, stable, farthest
first, no knob) and the immediate-mode submission API that replaced its retained quad store, with
narrow-phase view culling — see the `BatchRenderer` bullets above for all three rationales. Also
done: `BatchRenderer` capacity, now `Desc.max_quads` with amortised doubling instead of a hard
`error.TooManyQuads`.

Undone, roughly in the order they unblock each other:

1. **Text**, which is an atlas plus glyph metrics plus a layout pass. The atlas half now exists.
2. **Mipmaps.** Every image is created with `mip_levels = 1`, so a minified sprite aliases — visible
   in the sandbox already, which zooms. `src/assets/format/texture.zig` has the `generate_mipmaps` field
   commented out, so the shape is anticipated but the generation (a blit chain on the transfer
   queue) is not written.
3. **Move `on_render` to its own thread.** The upload path is already independent of frames, which
   was the groundwork: a loading thread submits to the transfer queue without touching the render
   thread. What remains is per-thread transfer command pools (pools are externally synchronised, and
   `TransferContext` still has one), turning `upload_lock` from a `tryLock` spin into a real mutex,
   and deciding how the app's update and render work hand off. The *render* side of that is now
   localized: `RenderContext.command_pool` is the one place a per-thread pool has to appear, rather
   than every render system's `init`.
4. **Move `Application`/`RuntimeContext` out of `core` into `runtime`.** The asset manager already
   went; this is the obvious next one. It would let `RuntimeContext` hold concrete runtime types
   directly, so `Assets` would no longer need a `core`-level vtable for the sake of one
   implementation. Pure cleanup — nothing is blocked on it.
5. **Streaming and eviction.** Nothing decides *when* to load or unload, and `texture()` returning
   `null` is only a startup transient rather than a steady-state signal.

Known gaps with no plan yet: audio (no subsystem at all), asset hot-reload, and offscreen sampling
from `BatchRenderer` — `Quad.texture` is now a plain `Texture.Handle`, because an offscreen target is
one image *per frame slot* and a single bindless index cannot name one. Restoring it means reserving
a per-frame range in the table. It has had no user since `FullscreenPass` replaced the composite
`BatchRenderer`. Bindless table slots are also never reclaimed, so an app that churns through more
than `max_textures` distinct textures exhausts the table — that is eviction, and it belongs with
streaming above.
