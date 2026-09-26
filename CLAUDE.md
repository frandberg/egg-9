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
- `zig build test` — run the `asset`, `core` and `engine` tests (registry/manifest/atlas JSON
  round-trips, uuid parsing, `ensureEntry` reconciliation, the atlas pixels-to-texcoords
  conversion, and `BatchRenderer`'s draw order, view culling and camera bounds). Scoped to those on
  purpose: it stays runnable while the rest of the tree is mid-refactor. Add modules to `addAssetTests` in `build.zig` as they gain
  tests. **A module needs a
  `test { _ = @import(...); }` block in its `root.zig`** naming the files with tests — without it
  the test binary builds, reports success and runs nothing.
- `zig build update-registry` — reconcile `sandbox/build.zig`'s `sandbox_assets` into
  `sandbox/assets/registry.json`. **Opt-in and never part of the default build**, because it writes
  a committed source file and because the artifact graph is built from `registry.json` at
  *configure* time — so a newly declared asset needs this run once before an ordinary `zig build`
  can see it. Reports `cached` and leaves the file byte-identical when nothing changed.
- `zig build install` — builds and installs the app **and its assets**: artifacts plus the
  generated `manifest.json` land in `<install-root>/Resources/Assets/artifacts/`, asset sources
  alongside them in `src/` for everything but a dist build (the manifest itself is identical for
  every kind). There is deliberately no separate
  "build the assets" step — installing is what produces them, so there is only ever one copy and
  one location to inspect.
- `zig build -DSBInstallKind=portable|dist` — build the sandbox for portable/dist installation
  (bundles MoltenVK on macOS instead of linking against a local Vulkan SDK install). `dist` also
  omits the asset sources.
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
    - `OffscreenTarget` is a render target the engine owns — a depth buffer, or colour for a later
      pass to sample. One handle stands for one image **per frame in flight**; the backend picks the
      right one, so two frames never write the same image. `Desc.format` decides depth vs colour.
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
  `FullscreenPass` and `SceneTarget` flat beside a shared `rendering/shaders/`. The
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
    moving the sources touched only that file's four `b.path(...)` calls. Asset loading no longer lives under
  `src/engine/` — see `src/assets/` above for the formats and `src/runtime/AssetManager/` for the
  loader. `engine/root.zig`'s `Asset` facade re-exports the vocabulary and both file formats, and
  deliberately has no `Manager`/`Config`: the loader is a runtime service reached via
  `ctx.assets()`, not something an app constructs.
  - **`Orthographic.Projection` is a union, not a height plus a mode flag**, so each convention
    carries only the parameter it needs and no field is ever meaningless. `fixed_scale` (pixels per
    world unit) keeps things the same size on screen and reveals more or less world on
    *both* axes; `fit_height`/`fit_width` pin one axis's world extent, which fixes the field of view
    in that axis at the cost of rescaling content when the window changes in it. This is a visible
    gameplay decision — a fitted axis means a player can widen the window to see further — so the
    camera makes the app choose rather than assuming, which is why `Desc.projection` has no
    default. `zoomBy` exists because the scalars move in opposite directions: zooming in *raises*
    pixels-per-unit but *lowers* a fitted extent.
  - **`BatchRenderer` is immediate, not retained: `draw` records, `render` consumes and clears.**
    It held a generational slot map of quads addressed by `QuadId`, and that was deleted. A retained
    store earns its keep by skipping vertex rewrites for unchanged quads, holding persistent GPU-side
    data, or amortising a culling structure — and it collected none of them, because `createBatch`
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
    every local vertex `z = 0` and `Transform2D.mat4` puts translation in row 3, so a quad's vertices
    all land on exactly that z. Extracting it at submission rather than gathering it during the sort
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
      would render correctly at depth 1 and tear at 3. At depths 1/2/4 the observed indices are
      exactly {0}, {0,1}, {0,1,2,3}.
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
      ceiling was invisible because `max_batch_size` was 1024, a sixteenth of it. Confirmed by
      putting `u16` back and watching 20k quads abort with "integer does not fit in destination
      type". The cost is 24 B of index data per quad instead of 12.
    - `uploadIndexData` heap-allocates its staging array. At 100k quads it is 2.4 MB, which no stack
      survives; it was a stack array when the count was fixed at 1024.
    - **`grow` must `flushUploads` before destroying the old buffers.** `createQuadBuffers` *stages*
      the new index data, and `destroyBuffer` refuses to run while any transfer batch is pending —
      it cannot tell our upload from an asset load mid-flight. Without the flush the first growth
      panics with "Cannot destroy buffer while transfer uploads are pending", which is how this was
      found. The flush also covers the unrelated-pending-upload case.
    - `ResourceManager.destroyBuffer` now waits for device idle, matching `destroyOffscreenTarget`
      and `destroySurface`. A dynamic buffer is one allocation per frame slot and frames may still be
      reading them, and there is no deferred-destruction queue. Buffers are destroyed on teardown and
      on growth, never per frame, so the stall is affordable.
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
      config translated by `queueConfig`. Eight types carry it —
      `Buffer.Slots`, `CommandPool.PerFrameCommandPool`, `Target.OffscreenTarget`, `Swapchain`,
      `ResourceManager` and `RenderContext`. The last three are generic only because they *hold* the others;
      `RenderPass` likewise, purely for its `*const ResourceManager` field. `FrameContext` is not
      generic — it has no per-frame arrays.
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
  the `"Sandbox"` name, `SBInstallKind`, the `sandbox_assets` specs. If one of those appears under
  `build/`, it is in the wrong file.
- **`sandbox/`** — a concrete `Application` (`sandbox/src/Application.zig`) declaring its own
  `Config` and implementing `onInit`/`onDeinit`/`onUpdate`/`onEvent`/`onRender` (the method set
  `application/reflect.zig` expects — `onInit`/`onDeinit` are required unconditionally,
  `onEvent`/`onRender` only when the corresponding service is enabled). `root.zig` wraps it as
  `app_desc` for the runtime to consume. Game/scene data (camera, batch renderer) lives here, owned
  by the app. The asset *manager* does not: the app names assets by uuid and gets them from
  `ctx.assets()`.
- **`build.zig`** (root) — the package's build-time API. A downstream `build.zig` doing
  `@import("egg_9")` sees this namespace and **nothing else**, so anything a consumer needs must be
  re-exported here: currently `App` and `assets`. Modules and artifacts travel the other route —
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
    `Modules` carries only fields with readers, plus the `shader_compiler` that both the engine's
    own shaders and an app's asset pipeline go through.
  - `app/App.zig` — an app *and how it is installed*. Installation isn't a separate concern: every
    input packaging needs (exe, name, asset tree, bundle config) is already a property of the app,
    so `app.install(kind)` is a method rather than a second namespace re-describing the same thing.
    Holding `name` as a field is what stops the executable name, `app_name` and `bundle_name`
    drifting apart. Re-exports the install vocabulary so callers need only this file.
  - `assets/assets.zig` + `assets/UpdateRegistry.zig` — the asset build graph; `internal/shaders.zig`
    — `compileShader`. `internal/` holds what a downstream consumer would never call directly
    (`createModules` isn't even cross-package callable: its `b.path("src/…")` would resolve against
    the *consumer's* tree).
  - `app/install.zig` — the packaging implementation (plain install, portable, macOS `.app` bundle
    with Info.plist generation and Vulkan SDK/MoltenVK bundling). Imports only `std` and
    `assets.zig`; it must **not** import `App.zig`, or the two become an import cycle.
  - **Every install kind installs the asset artifacts and `manifest.json`**, including `.default` —
    otherwise the ordinary `zig build sandbox` workflow has nothing to load. This is the *only*
    place assets get built; `sandbox/build.zig` does not install an asset directory of its own, and
    shouldn't — a second `createArtifacts` call would build a parallel graph writing the same
    content to a different path. Asset *sources* are
    installed too, except for `.dist`. `assetsSubpath` is the single definition of where the
    artifacts sit relative to the installed executable, handed to the runtime as an
    `install_options` **string** — never an `addOptionPath`, which would bake this machine's build
    cache path into the binary.
- **`src/assets/`** (module `asset`) — the asset vocabulary and both file formats.
  - **Pure `std`: this module has no named imports and must never gain one.** That is load-bearing,
    not stylistic — `build/assets/assets.zig` `@import`s these files by relative path, and build.zig's own
    compilation can only resolve `std`. The invariant is what lets the build graph *share* the
    registry/manifest code instead of re-implementing it, which it used to. Check with
    `grep -rn '@import("' src/assets/ | grep -v '\.zig")'` — it must report nothing but `std`.
    Formats only: *producing* artifacts is not here — see `build/assets/assets.zig`.
  - `uuid.zig` — `Uuid(tag)`, a v4 uuid newtype with `jsonStringify`/`jsonParse` hooks so uuids
    round-trip as canonical strings everywhere. Lives here, not in `utils`, because `asset` is its
    only consumer and because `utils` is a named module (see the invariant above).
  - `Kind` (texture/shader); `Uuid` (a kind-less asset id, what the file format stores) and the
    kind-typed `Handle`/`TextureHandle`/`ShaderHandle` built from it (`Handle.fromUuid`), which
    exist for type safety at *use* sites rather than in the file format; per-kind `MetaData`
    (`shader.zig`: stage/entry_point; `texture.zig`: color_space/usage) — plain data only, the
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
  - `registry.json` is the **source of truth**: hand-authorable and committed. `Registry.AssetSpec`
    + `Registry.ensureEntry` let a build declare entries it requires — see `UpdateRegistry` below.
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
    and never hand-authored. Carries the `shaders/<name>.spv` / `textures/<name>` /
    `atlases/<name>` artifact-path scheme (`artifactPath`) — **the single definition**, called both
    when writing `manifest.json` and when deciding where the build writes artifacts, so the two
    cannot drift. An atlas is the one entry that installs a *second* artifact, its page image, and
    that one is named by `meta.image` inside the layout rather than derived here — so there is still
    only one scheme.
  - **The manifest holds only what the runtime reads.** `Entry` is `{ artifact_path, metadata }` —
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
  - One `manifest.json` for every install kind — there is nothing in it to strip. `strip_source`
    survives only in `installAssets`, deciding whether `Assets/src/` is installed.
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
- **`build/assets/`** — the build-graph side, and the payoff for the
  pure-std invariant: `assets.zig` `@import`s `../../src/assets/root.zig` **wholesale** by
  relative path and uses `asset.Registry`/`asset.Manifest` directly. It holds no copy of the entry
  shape, no second JSON parser, and no second artifact-path scheme. `manifest.json` is rendered at
  configure time (`renderManifest`) with no subprocess at all, since its content is fully
  determined by `registry.json`.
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
  - `UpdateRegistry` is the one custom `Step` here, because writing a committed source file has no
    build primitive. Named to rhyme with `std.Build.Step.UpdateSourceFiles`, which carries the same
    warning about mutating the source tree during a normal build. It reconciles a slice of
    `AssetSpec`s into `registry.json`: **specified entries are owned by the Zig slice**
    (`source_path`/`metadata` overwritten, **uuid preserved**), **everything else is owned by the
    file** and never touched. The reconciliation itself lives in `Registry.ensureEntry` so it is
    unit-testable without a build graph; the step is a thin wrapper.

### Design principles

- Ownership stays explicit; no hidden global state, no engine-wide scene graph.
- `Runtime` owns the main loop and layer orchestration only; scene/game data belongs to the
  game/layer that uses it (e.g. a future `SceneRenderer`), not the runtime or engine core.
- Subsystems may keep their own subsystem-local data stores instead of a central ECS.
- It's fine to shape an API for future expansion, but unsupported cases must stay explicit (prefer a
  compile-time failure over an API that implies support the implementation doesn't have yet).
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
  (`App.zig`, `UpdateRegistry.zig`); **snake_case** for files and structs that act as namespaces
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

Two defects that are understood and deliberately unfixed — neither bites today, both will:

- **`App.create` mutates the shared `runtime` module.** `runtime_module.addImport("app", …)`
  rebinds a module `modules.zig` creates once, so a second app in one graph would silently get the
  first one's binding clobbered. Harmless with a single app; the fix is for `App.create` to
  instantiate its own runtime module, contained entirely within `App.zig`.
- **Build tools must be host-targeted.** `mr_glsl` and vulkan-zig's generator are built with
  `b.graph.host`, not the app's `target`. They *run* during the build, so targeting the app's
  platform makes every cross-compile fail with "unable to execute binaries from the target" before
  any of your own code is compiled. This is easy to reintroduce by copying the surrounding
  `.target = target` lines.
- **Building without installing doesn't compile.** `addInstallApp` is the only thing that provides
  the `install_options` module, and `src/runtime/assets.zig` imports it for `assets_subpath`. An
  exe built without an install step therefore fails from inside the engine, and nothing in the type
  system says the two are coupled.

## Next priorities

Done, kept for the rationale: asset tooling split into registry/manifest with `asset` pure-std and
shared by the build graph (`build/assets/` imports the real thing); the runtime asset loader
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
   in the sandbox already, which zooms. `src/assets/texture.zig` has the `generate_mipmaps` field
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
